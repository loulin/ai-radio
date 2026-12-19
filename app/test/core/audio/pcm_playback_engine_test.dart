import 'dart:async';
import 'dart:typed_data';

import 'package:ai_radio/src/core/audio/audio_playback_port.dart';
import 'package:ai_radio/src/core/audio/listen_socket.dart';
import 'package:ai_radio/src/core/audio/pcm_playback_engine.dart';
import 'package:ai_radio/src/core/audio/pcm_ring_buffer.dart';
import 'package:ai_radio/src/core/audio/pcm_sound_sink.dart';
import 'package:flutter_test/flutter_test.dart';

final Uri _listenUri = Uri.parse(
  'ws://127.0.0.1:3310/ws/media/rooms/main/listen',
);

Uint8List frames(int firstFrameId, int count) {
  final bytes = Uint8List(count * PcmFormat.bytesPerFrame);
  for (var frame = 0; frame < count; frame++) {
    final id = firstFrameId + frame;
    final start = frame * PcmFormat.bytesPerFrame;
    bytes[start] = id & 0xff;
    bytes[start + 1] = (id >> 8) & 0xff;
    for (var i = 2; i < PcmFormat.bytesPerFrame; i++) {
      bytes[start + i] = (id * 3 + i) & 0xff;
    }
  }
  return bytes;
}

class FakePcmSoundSink implements PcmSoundSink {
  final List<Uint8List> feeds = <Uint8List>[];
  final List<int> thresholds = <int>[];
  int setupCalls = 0;
  int releaseCalls = 0;
  int? sampleRate;
  int? channelCount;
  void Function(int remainingFrames)? feedCallback;
  Object? setupFailure;
  Object? feedFailure;

  @override
  Future<void> setup({
    required int sampleRate,
    required int channelCount,
  }) async {
    setupCalls++;
    this.sampleRate = sampleRate;
    this.channelCount = channelCount;
    final failure = setupFailure;
    if (failure != null) throw failure;
  }

  @override
  Future<void> setFeedThreshold(int frames) async {
    thresholds.add(frames);
  }

  @override
  void setFeedCallback(void Function(int remainingFrames)? callback) {
    feedCallback = callback;
  }

  @override
  Future<void> feed(Uint8List pcm16le) async {
    feeds.add(Uint8List.fromList(pcm16le));
    final failure = feedFailure;
    if (failure != null) throw failure;
  }

  @override
  Future<void> release() async {
    releaseCalls++;
    feedCallback = null;
  }

  void emitRemaining(int remainingFrames) {
    feedCallback?.call(remainingFrames);
  }

  List<int> get fedFrameIds {
    final ids = <int>[];
    for (final chunk in feeds) {
      expect(chunk.length % PcmFormat.bytesPerFrame, 0);
      for (var offset = 0; offset < chunk.length; offset += 1920) {
        ids.add(chunk[offset] | (chunk[offset + 1] << 8));
      }
    }
    return ids;
  }
}

class FakeListenSocket implements ListenSocket {
  final StreamController<Uint8List> _controller = StreamController<Uint8List>();
  int closeCalls = 0;

  @override
  Stream<Uint8List> get frames => _controller.stream;

  void send(List<int> bytes) {
    if (!_controller.isClosed) _controller.add(Uint8List.fromList(bytes));
  }

  /// Simulates the server closing the listen WebSocket.
  void finishFromServer() {
    if (!_controller.isClosed) _controller.close();
  }

  void failFromServer(Object error) {
    if (_controller.isClosed) return;
    _controller.addError(error);
    _controller.close();
  }

  @override
  Future<void> close() async {
    closeCalls++;
    if (!_controller.isClosed) await _controller.close();
  }
}

class _Harness {
  final FakePcmSoundSink sound = FakePcmSoundSink();
  final PcmRingBuffer ring = PcmRingBuffer();
  final List<FakeListenSocket> sockets = <FakeListenSocket>[];
  final List<Uri> uris = <Uri>[];
  final List<AudioPlaybackStatus> statuses = <AudioPlaybackStatus>[];
  int connectCalls = 0;
  Object? connectFailure;
  bool statusClosed = false;
  late final PcmPlaybackEngine engine;
  late final StreamSubscription<AudioPlaybackStatus> _subscription;

  _Harness({ListenSocketConnector? connector}) {
    engine = PcmPlaybackEngine(
      sound: sound,
      ringBuffer: ring,
      socketConnector: connector ?? _connect,
    );
    _subscription = engine.status.listen(
      statuses.add,
      onDone: () => statusClosed = true,
    );
  }

  Future<ListenSocket> _connect(Uri uri) async {
    connectCalls++;
    uris.add(uri);
    final failure = connectFailure;
    if (failure != null) throw failure;
    final socket = FakeListenSocket();
    sockets.add(socket);
    return socket;
  }

  FakeListenSocket get socket => sockets.last;

  Future<void> settle([int turns = 6]) async {
    for (var i = 0; i < turns; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> start([Uri? uri]) async {
    await engine.start(uri ?? _listenUri);
    await settle();
  }

  /// Buffers 8 frames (160 ms) and lets the engine emit playing + feed.
  Future<void> prime([int firstFrameId = 0]) async {
    socket.send(frames(firstFrameId, 8));
    await settle();
  }
}

void main() {
  group('PcmPlaybackEngine', () {
    late _Harness h;

    setUp(() {
      h = _Harness();
    });

    tearDown(() async {
      await h.engine.dispose();
      await h._subscription.cancel();
    });

    test(
      'start configures the 48 kHz mono sink and opens the listen socket',
      () async {
        await h.start();

        expect(h.uris, [_listenUri]);
        expect(h.connectCalls, 1);
        expect(h.sound.setupCalls, 1);
        expect(h.sound.sampleRate, 48000);
        expect(h.sound.channelCount, 1);
        expect(h.sound.thresholds, [PcmPlaybackEngine.feedThresholdFrames]);
        expect(PcmPlaybackEngine.feedThresholdFrames, 1920);
        expect(h.sound.feedCallback, isNotNull);
        expect(h.statuses, [AudioPlaybackStatus.buffering]);
        expect(h.engine.bufferedMillis, 0);
      },
    );

    test('waits for the 160 ms prebuffer before the first feed', () async {
      await h.start();

      h.socket.send(frames(0, 7));
      await h.settle();
      expect(h.ring.bufferedMillis, 140);
      expect(h.sound.feeds, isEmpty);
      expect(h.statuses, [AudioPlaybackStatus.buffering]);

      h.socket.send(frames(7, 1));
      await h.settle();
      expect(h.statuses, [
        AudioPlaybackStatus.buffering,
        AudioPlaybackStatus.playing,
      ]);
      expect(h.sound.feeds, hasLength(1));
      expect(h.sound.feeds.single.length, 3 * PcmFormat.bytesPerFrame);
      expect(h.sound.fedFrameIds, [0, 1, 2]);
      expect(h.engine.bufferedMillis, 100);
    });

    test(
      'tops the native queue up to the target on each feed callback',
      () async {
        await h.start();
        await h.prime();
        expect(h.sound.fedFrameIds, [0, 1, 2]);

        h.sound.emitRemaining(1920); // <= threshold (40 ms): ask for 1 frame
        await h.settle();
        expect(h.sound.feeds, hasLength(2));
        expect(h.sound.feeds.last.length, PcmFormat.bytesPerFrame);
        expect(h.sound.fedFrameIds, [0, 1, 2, 3]);
        expect(h.engine.bufferedMillis, 80);

        h.sound.emitRemaining(960); // 20 ms left: top up by two frames
        await h.settle();
        expect(h.sound.feeds, hasLength(3));
        expect(h.sound.feeds.last.length, 2 * PcmFormat.bytesPerFrame);
        expect(h.sound.fedFrameIds, [0, 1, 2, 3, 4, 5]);
        expect(h.engine.bufferedMillis, 40);

        // Remaining at or above the target needs no feed.
        h.sound.emitRemaining(2880);
        await h.settle();
        expect(h.sound.feeds, hasLength(3));
      },
    );

    test(
      'a drained native queue re-arms the prebuffer gate instead of stuttering',
      () async {
        await h.start();
        await h.prime();
        expect(h.ring.bufferedMillis, 100);

        h.sound.emitRemaining(0);
        await h.settle();
        expect(h.statuses.last, AudioPlaybackStatus.buffering);
        expect(h.sound.feeds, hasLength(1));

        // 100 ms is queued but below 160 ms, so nothing is fed yet.
        h.socket.send(frames(8, 2));
        await h.settle();
        expect(h.ring.bufferedMillis, 140);
        expect(h.sound.feeds, hasLength(1));

        h.socket.send(frames(10, 1));
        await h.settle();
        expect(h.statuses.last, AudioPlaybackStatus.playing);
        expect(h.sound.feeds, hasLength(2));
        // The oldest still-recent frames are fed first, not only the new ones.
        expect(h.sound.fedFrameIds, [0, 1, 2, 3, 4, 5]);
        expect(h.engine.bufferedMillis, 100);
      },
    );

    test(
      'trims the ring on overflow and keeps playing the newest audio',
      () async {
        await h.start();
        h.socket.send(frames(0, 33)); // 660 ms -> trimmed to 180 ms
        await h.settle();

        expect(h.statuses.last, AudioPlaybackStatus.playing);
        // 9 frames remain; the pump feeds 3 of them (60 ms).
        expect(h.sound.fedFrameIds, [24, 25, 26]);
        expect(h.engine.bufferedMillis, 120);
      },
    );

    test('handles binary chunks that split a frame', () async {
      await h.start();
      final bytes = frames(0, 8);
      h.socket.send(bytes.sublist(0, 1000));
      await h.settle();
      expect(h.sound.feeds, isEmpty);
      h.socket.send(bytes.sublist(1000));
      await h.settle();
      expect(h.statuses.last, AudioPlaybackStatus.playing);
      expect(h.sound.fedFrameIds, [0, 1, 2]);
    });

    test(
      'socket end reports disconnected, releases the sink, and allows restart',
      () async {
        await h.start();
        await h.prime();
        final oldSocket = h.socket;

        oldSocket.finishFromServer();
        await h.settle();
        expect(h.statuses.last, AudioPlaybackStatus.disconnected);
        expect(oldSocket.closeCalls, 1);
        expect(h.sound.releaseCalls, 1);
        expect(h.sound.feedCallback, isNull);
        expect(h.engine.bufferedMillis, 0);

        await h.start();
        expect(h.connectCalls, 2);
        expect(h.sound.setupCalls, 2);
        expect(h.statuses.last, AudioPlaybackStatus.buffering);
        await h.prime(40);
        expect(h.statuses.last, AudioPlaybackStatus.playing);
        expect(h.sound.fedFrameIds.sublist(3), [40, 41, 42]);
      },
    );

    test('a socket error is treated like a disconnect', () async {
      await h.start();
      await h.prime();
      h.socket.failFromServer(Exception('link lost'));
      await h.settle();
      expect(h.statuses.last, AudioPlaybackStatus.disconnected);
      expect(h.sound.releaseCalls, 1);
    });

    test(
      'a failed connect reports disconnected and releases the sink',
      () async {
        h.connectFailure = Exception('connection refused');
        await h.start();

        expect(h.statuses, [AudioPlaybackStatus.disconnected]);
        expect(h.connectCalls, 1);
        expect(h.sound.setupCalls, 1);
        expect(h.sound.releaseCalls, 1);
        expect(h.sound.feedCallback, isNull);

        h.connectFailure = null;
        await h.start();
        expect(h.connectCalls, 2);
        expect(h.statuses.last, AudioPlaybackStatus.buffering);
      },
    );

    test('a setup failure reports error without opening a socket', () async {
      h.sound.setupFailure = Exception('audio unit unavailable');
      await h.start();

      expect(h.statuses, [AudioPlaybackStatus.error]);
      expect(h.connectCalls, 0);
      expect(h.sound.setupCalls, 1);
      expect(h.sound.releaseCalls, 0);
      expect(h.sound.feedCallback, isNull);
    });

    test('a feed failure reports error and tears the session down', () async {
      await h.start();
      await h.prime();
      h.sound.feedFailure = Exception('feed failed');
      h.sound.emitRemaining(1920);
      await h.settle();

      expect(h.statuses.last, AudioPlaybackStatus.error);
      expect(h.sound.releaseCalls, 1);
      expect(h.sound.feedCallback, isNull);
      expect(h.socket.closeCalls, 1);
      expect(h.engine.bufferedMillis, 0);
    });

    test(
      'mute keeps the connection, discards audio, and resumes at the live edge',
      () async {
        await h.start();
        await h.prime();
        final feedCountAfterPrime = h.sound.feeds.length;

        await h.engine.setMuted(true);
        await h.settle();
        expect(h.statuses.last, AudioPlaybackStatus.paused);
        expect(h.engine.bufferedMillis, 0);

        h.socket.send(frames(50, 10));
        await h.settle();
        h.sound.emitRemaining(1920);
        await h.settle();
        expect(h.sound.feeds.length, feedCountAfterPrime);
        expect(h.engine.bufferedMillis, 0);

        await h.engine.setMuted(false);
        await h.settle();
        expect(h.statuses.last, AudioPlaybackStatus.buffering);
        h.socket.send(frames(70, 7));
        await h.settle();
        expect(h.sound.feeds.length, feedCountAfterPrime);
        expect(h.statuses.last, AudioPlaybackStatus.buffering);

        h.socket.send(frames(77, 1));
        await h.settle();
        expect(h.statuses.last, AudioPlaybackStatus.playing);
        expect(h.sound.feeds.length, feedCountAfterPrime + 1);
        expect(h.sound.feeds.last.length, 3 * PcmFormat.bytesPerFrame);
        // Data received while muted must never leak into the resumed audio.
        final resumed = h.sound.fedFrameIds.sublist(
          h.sound.fedFrameIds.length - 3,
        );
        expect(resumed, [70, 71, 72]);
      },
    );

    test(
      'stop releases everything and a later start is audible again',
      () async {
        await h.start();
        await h.prime();
        await h.engine.setMuted(true);
        await h.settle();
        final socketClosedBeforeStop = h.socket.closeCalls;

        await h.engine.stop();
        await h.settle();
        expect(h.statuses.last, AudioPlaybackStatus.idle);
        expect(h.engine.bufferedMillis, 0);
        expect(h.sound.releaseCalls, 1);
        expect(h.sound.feedCallback, isNull);
        expect(h.socket.closeCalls, socketClosedBeforeStop + 1);

        final feedsAfterStop = h.sound.feeds.length;
        h.sound.emitRemaining(0); // callback was cleared by stop
        await h.settle();
        expect(h.sound.feeds.length, feedsAfterStop);

        await h.start();
        expect(h.connectCalls, 2);
        await h.prime(100);
        expect(h.statuses.last, AudioPlaybackStatus.playing);
        expect(h.sound.feeds.last.length, 3 * PcmFormat.bytesPerFrame);
      },
    );

    test('a second start supersedes the first before it connects', () async {
      final secondUri = Uri.parse(
        'ws://127.0.0.1:3310/ws/media/rooms/other/listen',
      );
      final first = h.engine.start(_listenUri);
      final second = h.engine.start(secondUri);
      await Future.wait([first, second]);
      await h.settle();

      expect(h.connectCalls, 1);
      expect(h.uris, [secondUri]);
      expect(h.sound.setupCalls, 1);
      expect(h.statuses, [AudioPlaybackStatus.buffering]);
    });

    test('stop cancels a connect that is still pending', () async {
      final pending = Completer<ListenSocket>();
      var connects = 0;
      final engine = PcmPlaybackEngine(
        sound: h.sound,
        socketConnector: (uri) {
          connects++;
          return pending.future;
        },
      );
      final statuses = <AudioPlaybackStatus>[];
      final sub = engine.status.listen(statuses.add);
      addTearDown(() async {
        await sub.cancel();
        await engine.dispose();
      });

      final startFuture = engine.start(_listenUri);
      await h.settle();
      expect(connects, 1);
      expect(h.sound.setupCalls, 1);

      await engine.stop();
      expect(statuses, [AudioPlaybackStatus.idle]);
      expect(h.sound.releaseCalls, 1);

      final lateSocket = FakeListenSocket();
      pending.complete(lateSocket);
      await startFuture;
      await h.settle();
      expect(lateSocket.closeCalls, 1);
      expect(h.sound.setupCalls, 1);
    });

    test(
      'dispose closes the status stream, releases resources, and is idempotent',
      () async {
        await h.start();
        await h.prime();

        await h.engine.dispose();
        await h.settle();
        expect(h.sound.releaseCalls, 1);
        expect(h.socket.closeCalls, 1);
        expect(h.statusClosed, isTrue);
        expect(h.engine.bufferedMillis, 0);

        await h.engine.dispose();
        await h.engine.start(_listenUri);
        await h.engine.stop();
        await h.engine.setMuted(true);
        await h.settle();
        expect(h.connectCalls, 1);
        expect(h.sound.setupCalls, 1);
        expect(h.sound.releaseCalls, 1);
      },
    );
  });
}
