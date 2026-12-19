import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'audio_playback_port.dart';
import 'listen_socket.dart';
import 'pcm_ring_buffer.dart';
import 'pcm_sound_sink.dart';

/// Production [AudioPlaybackPort] for the 48 kHz mono PCM16 listen stream.
///
/// Responsibilities:
/// * open the listen WebSocket and re-frame binary messages into 20 ms frames;
/// * hold them in a bounded [PcmRingBuffer] (160 ms prebuffer, 650 ms upper
///   bound, trim back to 180 ms on overflow);
/// * drive `flutter_pcm_sound` from its feed callback, topping the native
///   queue up to a small target instead of dumping the whole buffer;
/// * report [AudioPlaybackStatus] transitions for the controller.
///
/// Reconnection is deliberately *not* implemented here: the engine reports
/// [AudioPlaybackStatus.disconnected] and the controller schedules the retry.
const Object _cancelledWhileConnecting = Object();

class PcmPlaybackEngine implements AudioPlaybackPort {
  PcmPlaybackEngine({
    PcmSoundSink? sound,
    ListenSocketConnector? socketConnector,
    PcmRingBuffer? ringBuffer,
  }) : _sound = sound ?? const FlutterPcmSoundSink(),
       _connectSocket = socketConnector ?? connectListenSocket,
       _ring = ringBuffer ?? PcmRingBuffer();

  /// Native queue size at which the plugin asks for more samples (40 ms).
  static const int feedThresholdFrames = PcmFormat.samplesPerFrame * 2;

  /// Native queue level the pump tops up to after a feed callback (60 ms).
  static const int targetBufferedFrames = PcmFormat.samplesPerFrame * 3;

  static const int _maxFramesPerFeed = 4;

  final PcmSoundSink _sound;
  final ListenSocketConnector _connectSocket;
  final PcmRingBuffer _ring;

  final StreamController<AudioPlaybackStatus> _statusController =
      StreamController<AudioPlaybackStatus>.broadcast();

  Future<void> _queue = Future<void>.value();
  Future<void>? _disposeFuture;

  /// Incremented whenever the desired session changes. Async continuations
  /// and callbacks compare their captured value against this before acting.
  int _session = 0;
  bool _disposed = false;
  bool _sessionActive = false;
  bool _soundPrepared = false;
  bool _muted = false;
  bool _feeding = false;
  int _nativeRemainingFrames = 0;

  ListenSocket? _socket;
  StreamSubscription<Uint8List>? _frameSubscription;
  Completer<void>? _cancelConnect;

  bool _pumpScheduled = false;
  bool _pumpRunning = false;
  bool _pumpAgain = false;

  @override
  int get bufferedMillis => _ring.bufferedMillis;

  @override
  Stream<AudioPlaybackStatus> get status => _statusController.stream;

  /// Serializes session mutations (start/stop/setMuted/dispose) so platform
  /// setup and teardown can never interleave across two sessions.
  Future<void> _enqueue(Future<void> Function() action) {
    final completer = Completer<void>();
    _queue = _queue.then((_) async {
      try {
        await action();
        completer.complete();
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  @override
  Future<void> start(Uri listenUri) {
    if (_disposed) return Future<void>.value();
    final session = _bumpSession();
    return _enqueue(() => _runStart(session, listenUri));
  }

  /// Starts a new generation and wakes up an in-flight socket connect so a
  /// stop/new start/dispose does not have to wait for the network timeout.
  int _bumpSession() {
    final session = ++_session;
    final cancel = _cancelConnect;
    _cancelConnect = null;
    if (cancel != null && !cancel.isCompleted) cancel.complete();
    return session;
  }

  Future<void> _runStart(int session, Uri listenUri) async {
    if (_disposed || session != _session) return;
    await _releaseSession();
    if (_disposed || session != _session) return;

    _sessionActive = true;
    _nativeRemainingFrames = 0;

    try {
      await _sound.setup(
        sampleRate: PcmFormat.sampleRate,
        channelCount: PcmFormat.channelCount,
      );
      if (_disposed || session != _session) return;
      _soundPrepared = true;
      await _sound.setFeedThreshold(feedThresholdFrames);
      if (_disposed || session != _session) return;
      _sound.setFeedCallback(
        (remainingFrames) => _onFeedEvent(session, remainingFrames),
      );
    } catch (_) {
      _failCurrent(session, AudioPlaybackStatus.error);
      return;
    }

    if (_disposed || session != _session) return;

    final cancel = Completer<void>();
    _cancelConnect = cancel;
    final Future<ListenSocket> socketFuture;
    try {
      socketFuture = _connectSocket(listenUri);
    } catch (_) {
      _failCurrent(session, AudioPlaybackStatus.disconnected);
      return;
    }
    final Object? connected;
    try {
      connected = await Future.any<Object?>([
        socketFuture,
        cancel.future.then((_) => _cancelledWhileConnecting),
      ]);
    } catch (_) {
      _cancelConnect = null;
      if (!_disposed && session == _session) {
        _failCurrent(session, AudioPlaybackStatus.disconnected);
      }
      return;
    }
    if (identical(connected, _cancelledWhileConnecting)) {
      // A stop/new start/dispose superseded this attempt while connecting.
      // Close the late socket in the background; the superseding action
      // already releases the sink from the serialized queue.
      unawaited(
        socketFuture.then<void>((socket) async {
          try {
            await socket.close();
          } catch (_) {
            // Best effort.
          }
        }, onError: (Object _, StackTrace _) {}),
      );
      return;
    }
    _cancelConnect = null;
    final ListenSocket socket;
    try {
      socket = connected as ListenSocket;
    } catch (_) {
      _failCurrent(session, AudioPlaybackStatus.disconnected);
      return;
    }
    if (_disposed || session != _session) {
      try {
        await socket.close();
      } catch (_) {
        // Best effort; the superseding action releases the rest.
      }
      return;
    }

    _socket = socket;
    _frameSubscription = socket.frames.listen(
      (frame) => _onFrame(session, frame),
      onError: (Object _, StackTrace _) =>
          _failCurrent(session, AudioPlaybackStatus.disconnected),
      onDone: () => _failCurrent(session, AudioPlaybackStatus.disconnected),
      cancelOnError: true,
    );
    _emit(_muted ? AudioPlaybackStatus.paused : AudioPlaybackStatus.buffering);
  }

  @override
  Future<void> stop() {
    if (_disposed) return Future<void>.value();
    _bumpSession();
    return _enqueue(() async {
      if (_disposed) return;
      _sessionActive = false;
      await _releaseSession();
      _muted = false;
      _emit(AudioPlaybackStatus.idle);
    });
  }

  @override
  Future<void> setMuted(bool muted) {
    if (_disposed) return Future<void>.value();
    return _enqueue(() async {
      if (_disposed) return;
      if (_muted == muted) return;
      _muted = muted;
      if (!_sessionActive) return;
      _feeding = false;
      _ring.reset();
      // After a 160 ms prebuffer wait the native queue has drained, so the
      // engine starts counting from zero again on unmute.
      _nativeRemainingFrames = 0;
      if (muted) {
        _emit(AudioPlaybackStatus.paused);
        return;
      }
      if (_socket == null) {
        // Still connecting: _runStart announces the post-connect state.
        return;
      }
      _emit(AudioPlaybackStatus.buffering);
      _maybeBeginFeeding(_session);
    });
  }

  @override
  Future<void> dispose() {
    final existing = _disposeFuture;
    if (existing != null) return existing;
    _disposed = true;
    _bumpSession();
    final future = _enqueue(() async {
      _sessionActive = false;
      await _releaseSession();
      if (!_statusController.isClosed) {
        await _statusController.close();
      }
    });
    _disposeFuture = future;
    return future;
  }

  void _onFrame(int session, Uint8List frame) {
    if (_disposed || session != _session || !_sessionActive) return;
    // While muted incoming audio is discarded so resuming returns to the
    // live edge instead of replaying stale, delayed audio.
    if (_muted) return;
    _ring.append(frame);
    _maybeBeginFeeding(session);
  }

  void _onFeedEvent(int session, int remainingFrames) {
    if (_disposed || session != _session) return;
    _nativeRemainingFrames = remainingFrames;
    if (_muted || _socket == null || !_sessionActive) return;
    if (remainingFrames == 0) {
      // The native queue drained: re-arm the 160 ms prebuffer gate so a new
      // burst does not stutter through the speaker frame by frame.
      if (_feeding) {
        _feeding = false;
        _emit(AudioPlaybackStatus.buffering);
      }
      _maybeBeginFeeding(session);
      return;
    }
    if (!_feeding) return;
    _schedulePump(session);
  }

  void _maybeBeginFeeding(int session) {
    if (_disposed || session != _session) return;
    if (_muted || _socket == null || !_sessionActive) return;
    if (_feeding || _ring.lengthBytes < PcmFormat.prebufferBytes) return;
    _feeding = true;
    _emit(AudioPlaybackStatus.playing);
    _schedulePump(session);
  }

  bool _canFeed(int session) =>
      !_disposed &&
      session == _session &&
      _sessionActive &&
      _socket != null &&
      _feeding &&
      !_muted;

  void _schedulePump(int session) {
    if (_disposed || session != _session) return;
    if (_pumpRunning) {
      _pumpAgain = true;
      return;
    }
    if (_pumpScheduled) return;
    _pumpScheduled = true;
    scheduleMicrotask(() {
      _pumpScheduled = false;
      if (_disposed) return;
      // Use the session current at execution time: a queued microtask must not
      // be lost just because the previous session was replaced.
      unawaited(_pump(_session));
    });
  }

  Future<void> _pump(int session) async {
    if (_pumpRunning) {
      _pumpAgain = true;
      return;
    }
    _pumpRunning = true;
    try {
      do {
        _pumpAgain = false;
        if (_disposed || session != _session) break;
        while (_canFeed(session)) {
          final deficit = targetBufferedFrames - _nativeRemainingFrames;
          if (deficit <= 0) break;
          final availableFrames = _ring.availableFrames;
          if (availableFrames == 0) break;
          var frames =
              (deficit + PcmFormat.samplesPerFrame - 1) ~/
              PcmFormat.samplesPerFrame;
          frames = math.min(
            frames,
            math.min(availableFrames, _maxFramesPerFeed),
          );
          final bytes = _ring.takeFrames(frames);
          if (bytes == null) break;
          _nativeRemainingFrames += frames * PcmFormat.samplesPerFrame;
          try {
            await _sound.feed(bytes);
          } catch (_) {
            if (!_disposed && session == _session) {
              _failCurrent(session, AudioPlaybackStatus.error);
            }
            return;
          }
          if (_disposed || session != _session) break;
        }
      } while (_pumpAgain && !_disposed && session == _session);
    } finally {
      _pumpRunning = false;
      if (_pumpAgain && !_disposed) {
        _pumpAgain = false;
        _schedulePump(_session);
      }
    }
  }

  /// Invalidates [session] and queues its teardown plus a status event.
  void _failCurrent(int session, AudioPlaybackStatus status) {
    if (_disposed || session != _session) return;
    final token = _bumpSession();
    _sessionActive = false;
    _feeding = false;
    unawaited(
      _enqueue(() async {
        if (_disposed || token != _session) return;
        await _releaseSession();
        _emit(status);
      }),
    );
  }

  Future<void> _releaseSession() async {
    final subscription = _frameSubscription;
    _frameSubscription = null;
    if (subscription != null) {
      try {
        await subscription.cancel();
      } catch (_) {
        // The stream may already be closed.
      }
    }
    final socket = _socket;
    _socket = null;
    if (socket != null) {
      try {
        await socket.close();
      } catch (_) {
        // Best effort teardown.
      }
    }
    _ring.reset();
    _feeding = false;
    _nativeRemainingFrames = 0;
    _pumpAgain = false;
    if (_soundPrepared) {
      _soundPrepared = false;
      try {
        _sound.setFeedCallback(null);
      } catch (_) {
        // Best effort teardown.
      }
      try {
        await _sound.release();
      } catch (_) {
        // Best effort teardown.
      }
    }
  }

  void _emit(AudioPlaybackStatus status) {
    if (_disposed || _statusController.isClosed) return;
    _statusController.add(status);
  }
}
