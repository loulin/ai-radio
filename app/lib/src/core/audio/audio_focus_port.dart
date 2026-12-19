import 'dart:async';

import 'package:audio_session/audio_session.dart';

/// Platform audio focus/interruption seam for [AudioController].
///
/// The controller reacts to [pauseRequests] by pausing local playback. It
/// never auto-resumes on an interruption-end event: the listener must tap play.
abstract interface class AudioFocusPort {
  /// Emits whenever local playback should pause now: an OS interruption began
  /// (call, another app taking focus), the route became noisy (headphones
  /// unplugged), or audio focus was lost. Never emits a resume signal.
  Stream<void> get pauseRequests;

  /// Configures a music/playback audio session and requests audio focus.
  Future<void> activate();

  /// Releases audio focus; safe to call when inactive.
  Future<void> deactivate();

  /// Cancels listeners and closes [pauseRequests]. Idempotent.
  Future<void> dispose();
}

/// `audio_session` backed implementation used on iOS and Android.
///
/// It configures [AudioSessionConfiguration.music] once and treats every
/// interruption begin (including duck) plus becoming-noisy as a pause request.
/// Asking Android to pause when ducked keeps the OS callback semantics aligned
/// with the app's own pause behavior.
class AudioSessionAudioFocusPort implements AudioFocusPort {
  final StreamController<void> _pauseRequests =
      StreamController<void>.broadcast();

  AudioSession? _session;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSubscription;
  StreamSubscription<void>? _noisySubscription;
  bool _configured = false;
  bool _disposed = false;

  @override
  Stream<void> get pauseRequests => _pauseRequests.stream;

  Future<AudioSession> _ensureSession() async {
    final loaded = _session;
    if (loaded != null) return loaded;
    final session = await AudioSession.instance;
    _session = session;
    return session;
  }

  Future<void> _ensureConfigured() async {
    if (_configured || _disposed) return;
    final session = await _ensureSession();
    if (_disposed || _configured) return;
    await session.configure(
      const AudioSessionConfiguration.music().copyWith(
        androidWillPauseWhenDucked: true,
      ),
    );
    if (_disposed) return;
    _interruptionSubscription ??= session.interruptionEventStream.listen((
      event,
    ) {
      if (event.begin) _requestPause();
    });
    _noisySubscription ??= session.becomingNoisyEventStream.listen(
      (_) => _requestPause(),
    );
    _configured = true;
  }

  void _requestPause() {
    if (_disposed || _pauseRequests.isClosed) return;
    _pauseRequests.add(null);
  }

  @override
  Future<void> activate() async {
    if (_disposed) return;
    await _ensureConfigured();
    if (_disposed) return;
    final session = _session;
    if (session == null) return;
    await session.setActive(true);
  }

  @override
  Future<void> deactivate() async {
    if (_disposed) return;
    final session = _session;
    if (session == null || !session.isConfigured) return;
    await session.setActive(false);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final interruption = _interruptionSubscription;
    _interruptionSubscription = null;
    final noisy = _noisySubscription;
    _noisySubscription = null;
    try {
      await interruption?.cancel();
      await noisy?.cancel();
    } finally {
      if (!_pauseRequests.isClosed) await _pauseRequests.close();
    }
  }
}
