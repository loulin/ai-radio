import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_config.dart';
import 'audio_focus_port.dart';
import 'audio_playback_port.dart';
import 'pcm_playback_engine.dart';

/// Local listening state of this device.
///
/// This is deliberately separate from the station's authoritative
/// `playback_state`: the controller never calls the control-plane pause or
/// resume endpoints and does not auto-start when the station starts playing.
enum AudioPhase {
  /// The user has not started listening on this device.
  notStarted,

  /// Listening was requested and the first prebuffered frame is awaited.
  starting,

  /// Audio is being rendered to the device speaker.
  listening,

  /// The user (or an OS audio interruption) paused local playback.
  paused,

  /// The listen stream dropped and a backed-off reconnect is in progress.
  reconnecting,

  /// The platform playback sink failed. A user retry starts a new session.
  error,
}

/// Immutable state exposed by [audioControllerProvider].
@immutable
class AudioState {
  const AudioState({required this.phase, this.retryAttempt = 0});

  static const AudioState initial = AudioState(phase: AudioPhase.notStarted);

  final AudioPhase phase;

  /// Number of reconnect attempts scheduled since the last audible frame.
  final int retryAttempt;

  /// Whether a listen session is wanted (including paused/reconnecting).
  bool get isActive =>
      phase == AudioPhase.starting ||
      phase == AudioPhase.listening ||
      phase == AudioPhase.paused ||
      phase == AudioPhase.reconnecting;

  AudioState copyWith({AudioPhase? phase, int? retryAttempt}) => AudioState(
    phase: phase ?? this.phase,
    retryAttempt: retryAttempt ?? this.retryAttempt,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AudioState &&
          other.phase == phase &&
          other.retryAttempt == retryAttempt;

  @override
  int get hashCode => Object.hash(phase, retryAttempt);

  @override
  String toString() => 'AudioState($phase, retryAttempt: $retryAttempt)';
}

/// Exponential reconnect backoff for the listen WebSocket.
///
/// The first failure waits [initialDelay], then each further failure waits
/// [multiplier] times longer until [maxDelay]. The default 1 s -> 1.5x -> 10 s
/// mirrors the control-plane socket policy.
@immutable
class AudioRetryPolicy {
  const AudioRetryPolicy({
    this.initialDelay = const Duration(seconds: 1),
    this.multiplier = 1.5,
    this.maxDelay = const Duration(seconds: 10),
  }) : assert(multiplier > 0);

  final Duration initialDelay;
  final double multiplier;
  final Duration maxDelay;

  /// Delay before reconnect attempt number [attempt] (zero-based).
  Duration delayFor(int attempt) {
    if (attempt < 0) {
      throw RangeError.value(attempt, 'attempt', 'must not be negative');
    }
    if (initialDelay <= Duration.zero || maxDelay <= Duration.zero) {
      return Duration.zero;
    }
    final micros = initialDelay.inMicroseconds * math.pow(multiplier, attempt);
    if (micros >= maxDelay.inMicroseconds) return maxDelay;
    return Duration(microseconds: micros.round());
  }
}

/// Default playback port: the production PCM engine.
final audioPlaybackPortProvider = Provider<AudioPlaybackPort>((ref) {
  final port = PcmPlaybackEngine();
  ref.onDispose(() => unawaited(port.dispose()));
  return port;
});

/// Default audio focus/interruption port backed by `audio_session`.
final audioFocusPortProvider = Provider<AudioFocusPort>((ref) {
  final focus = AudioSessionAudioFocusPort();
  ref.onDispose(() => unawaited(focus.dispose()));
  return focus;
});

/// Reconnect backoff policy; override with zero delays in widget tests.
final audioRetryPolicyProvider = Provider<AudioRetryPolicy>(
  (ref) => const AudioRetryPolicy(),
);

/// Listen WebSocket URI derived from the active room configuration (`listenUri`).
final audioListenUriProvider = Provider<Uri>(
  (ref) => ref.watch(effectiveAppConfigProvider).listenUri,
);

/// Root-scoped local listening controller.
final audioControllerProvider = NotifierProvider<AudioController, AudioState>(
  AudioController.new,
);

/// Owns the local listening state machine.
///
/// * [startListening] begins a session; it never touches the control plane.
/// * [pauseLocal]/[resumeLocal] mute and unmute only this device, keeping the
///   listen socket and buffering alive (muting discards incoming audio so
///   resuming returns to the live edge).
/// * A dropped listen socket enters [AudioPhase.reconnecting] and retries with
///   [AudioRetryPolicy] backoff. A successful playback resets the backoff.
/// * OS interruptions (call, other audio, headphones unplugged) call
///   [pauseLocal]; the controller never auto-resumes after one.
/// * [stopListening] clears the session and local pause; [toggle] maps the
///   primary button: start/error -> start, listening -> pause, paused ->
///   resume, and is a no-op during transient starting/reconnecting states.
/// * [ref.onDispose] cancels timers/subscriptions and releases the port and
///   audio focus so a disposed provider leaves no live session behind.
class AudioController extends Notifier<AudioState> {
  AudioPlaybackPort? _port;
  AudioFocusPort? _focus;
  AudioRetryPolicy? _retryPolicy;

  StreamSubscription<AudioPlaybackStatus>? _statusSubscription;
  StreamSubscription<void>? _focusSubscription;
  Timer? _retryTimer;

  /// Bumped whenever the desired session changes (start/stop/error/dispose)
  /// so async continuations can detect that they are stale.
  int _epoch = 0;
  int _retryAttempt = 0;
  bool _sessionWanted = false;
  bool _locallyPaused = false;
  bool _focusActive = false;
  bool _disposed = false;

  @override
  AudioState build() {
    _port = ref.read(audioPlaybackPortProvider);
    _focus = ref.read(audioFocusPortProvider);
    _retryPolicy = ref.read(audioRetryPolicyProvider);
    _disposed = false;
    _statusSubscription = _port!.status.listen(_onPlaybackStatus);
    _focusSubscription = _focus!.pauseRequests.listen(
      (_) => unawaited(pauseLocal()),
    );
    ref.listen<Uri>(audioListenUriProvider, (Uri? previous, Uri next) {
      if (previous == null || previous == next) return;
      if (_disposed || !_sessionWanted) return;
      unawaited(_reconnectForRoomSwitch(next));
    });
    ref.onDispose(_dispose);
    return AudioState.initial;
  }

  /// Starts a fresh listen session from notStarted or error.
  ///
  /// Calling it while starting/listening/reconnecting is a no-op; calling it
  /// while paused resumes local playback.
  Future<void> startListening() async {
    if (_disposed) return;
    final phase = state.phase;
    if (phase == AudioPhase.starting ||
        phase == AudioPhase.listening ||
        phase == AudioPhase.reconnecting) {
      return;
    }
    if (phase == AudioPhase.paused) return resumeLocal();

    _epoch++;
    final epoch = _epoch;
    _sessionWanted = true;
    _locallyPaused = false;
    _retryAttempt = 0;
    _cancelRetryTimer();
    state = const AudioState(phase: AudioPhase.starting);

    await _activateFocus();
    if (!_isCurrent(epoch)) return;

    try {
      await _port!.start(ref.read(audioListenUriProvider));
    } catch (_) {
      if (_isCurrent(epoch)) _enterError();
    }
  }

  Future<void> _reconnectForRoomSwitch(Uri nextUri) async {
    if (_disposed || !_sessionWanted) return;
    _epoch++;
    final epoch = _epoch;
    _retryAttempt = 0;
    _cancelRetryTimer();
    state = const AudioState(phase: AudioPhase.reconnecting);
    await _stopPortQuietly();
    if (!_isCurrent(epoch)) return;
    try {
      await _port!.start(nextUri);
    } catch (_) {
      if (_isCurrent(epoch)) _handleDisconnected();
    }
  }

  /// Stops the local session and returns to [AudioPhase.notStarted].
  Future<void> stopListening() async {
    if (_disposed) return;
    final hadSession = _sessionWanted || state.phase != AudioPhase.notStarted;
    _epoch++;
    _sessionWanted = false;
    _locallyPaused = false;
    _retryAttempt = 0;
    _cancelRetryTimer();
    if (state.phase != AudioPhase.notStarted) state = AudioState.initial;
    if (!hadSession) return;
    await _deactivateFocus();
    await _stopPortQuietly();
  }

  /// Pauses (mutes) local playback without ending the listen session.
  Future<void> pauseLocal() async {
    if (_disposed || !_sessionWanted || _locallyPaused) return;
    final phase = state.phase;
    if (phase == AudioPhase.notStarted || phase == AudioPhase.error) return;
    final epoch = _epoch;
    _locallyPaused = true;
    if (phase == AudioPhase.starting || phase == AudioPhase.listening) {
      state = AudioState(phase: AudioPhase.paused, retryAttempt: _retryAttempt);
    }
    try {
      await _port!.setMuted(true);
    } catch (_) {
      if (_isCurrent(epoch)) _enterError();
    }
  }

  /// Undoes [pauseLocal]. The engine rebuilds its 160 ms prebuffer first.
  Future<void> resumeLocal() async {
    if (_disposed || !_sessionWanted || !_locallyPaused) return;
    final epoch = _epoch;
    _locallyPaused = false;
    if (state.phase == AudioPhase.paused) {
      state = AudioState(
        phase: AudioPhase.listening,
        retryAttempt: _retryAttempt,
      );
    }
    try {
      await _port!.setMuted(false);
    } catch (_) {
      if (_isCurrent(epoch)) _enterError();
    }
  }

  /// Maps the primary play/pause button to a local action.
  Future<void> toggle() {
    switch (state.phase) {
      case AudioPhase.notStarted:
      case AudioPhase.error:
        return startListening();
      case AudioPhase.listening:
        return pauseLocal();
      case AudioPhase.paused:
        return resumeLocal();
      case AudioPhase.starting:
      case AudioPhase.reconnecting:
        return Future<void>.value();
    }
  }

  void _onPlaybackStatus(AudioPlaybackStatus status) {
    if (_disposed || !_sessionWanted) return;
    switch (status) {
      case AudioPlaybackStatus.idle:
      case AudioPlaybackStatus.buffering:
        // buffering keeps starting/reconnecting until the first frame plays.
        return;
      case AudioPlaybackStatus.playing:
        _cancelRetryTimer();
        _retryAttempt = 0;
        if (_locallyPaused) {
          state = const AudioState(phase: AudioPhase.paused);
          unawaited(_muteAgain());
          return;
        }
        if (state.phase != AudioPhase.listening) {
          state = const AudioState(phase: AudioPhase.listening);
        }
        return;
      case AudioPlaybackStatus.paused:
        if (!_locallyPaused) return;
        _cancelRetryTimer();
        _retryAttempt = 0;
        if (state.phase != AudioPhase.paused) {
          state = const AudioState(phase: AudioPhase.paused);
        }
        return;
      case AudioPlaybackStatus.disconnected:
        _handleDisconnected();
        return;
      case AudioPlaybackStatus.error:
        _enterError();
        return;
    }
  }

  Future<void> _muteAgain() async {
    final epoch = _epoch;
    try {
      await _port!.setMuted(true);
    } catch (_) {
      if (_isCurrent(epoch)) _enterError();
    }
  }

  void _handleDisconnected() {
    if (_disposed || !_sessionWanted) return;
    if (state.phase == AudioPhase.notStarted ||
        state.phase == AudioPhase.error) {
      return;
    }
    if (state.phase != AudioPhase.reconnecting) {
      state = AudioState(
        phase: AudioPhase.reconnecting,
        retryAttempt: _retryAttempt,
      );
    }
    if (_retryTimer != null) return;
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed || !_sessionWanted) return;
    _cancelRetryTimer();
    final delay = _retryPolicy!.delayFor(_retryAttempt);
    _retryAttempt++;
    state = AudioState(
      phase: AudioPhase.reconnecting,
      retryAttempt: _retryAttempt,
    );
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      unawaited(_attemptReconnect());
    });
  }

  Future<void> _attemptReconnect() async {
    if (_disposed || !_sessionWanted) return;
    final epoch = _epoch;
    try {
      await _port!.start(ref.read(audioListenUriProvider));
    } catch (_) {
      if (!_isCurrent(epoch)) return;
      _handleDisconnected();
    }
  }

  void _enterError() {
    if (_disposed) return;
    _sessionWanted = false;
    _locallyPaused = false;
    _epoch++;
    _retryAttempt = 0;
    _cancelRetryTimer();
    state = const AudioState(phase: AudioPhase.error);
    unawaited(_deactivateFocus());
    unawaited(_stopPortQuietly());
  }

  bool _isCurrent(int epoch) => !_disposed && epoch == _epoch;

  void _cancelRetryTimer() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  Future<void> _activateFocus() async {
    final focus = _focus;
    if (focus == null) return;
    try {
      await focus.activate();
      _focusActive = true;
    } catch (_) {
      // Audio focus is an OS courtesy; a failure to configure it must not
      // prevent the listen stream itself from starting.
    }
  }

  Future<void> _deactivateFocus() async {
    if (!_focusActive) return;
    _focusActive = false;
    final focus = _focus;
    if (focus == null) return;
    try {
      await focus.deactivate();
    } catch (_) {
      // Best effort during stop/teardown.
    }
  }

  Future<void> _stopPortQuietly() async {
    final port = _port;
    if (port == null) return;
    try {
      await port.stop();
    } catch (_) {
      // Best effort during stop/teardown.
    }
  }

  void _dispose() {
    if (_disposed) return;
    _disposed = true;
    _sessionWanted = false;
    _epoch++;
    _cancelRetryTimer();
    final statusSubscription = _statusSubscription;
    _statusSubscription = null;
    if (statusSubscription != null) {
      unawaited(statusSubscription.cancel());
    }
    final focusSubscription = _focusSubscription;
    _focusSubscription = null;
    if (focusSubscription != null) {
      unawaited(focusSubscription.cancel());
    }
    if (_focusActive) {
      _focusActive = false;
      final focus = _focus;
      if (focus != null) unawaited(_safeDeactivateFocus(focus));
    }
    final port = _port;
    _port = null;
    if (port != null) unawaited(port.dispose());
    final focus = _focus;
    _focus = null;
    if (focus != null) unawaited(focus.dispose());
  }

  Future<void> _safeDeactivateFocus(AudioFocusPort focus) async {
    try {
      await focus.deactivate();
    } catch (_) {
      // Best effort during dispose.
    }
  }
}
