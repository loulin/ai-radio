/// Lifecycle of the audio a port is currently responsible for.
///
/// The port reports what the *audio output* is doing. The higher-level
/// [AudioPhase] owned by the controller additionally covers reconnection and
/// user intent, and is the only state UI should render.
enum AudioPlaybackStatus {
  /// No session is active; nothing is playing and no socket is open.
  idle,

  /// A session is connected but has not yet collected the 160 ms prebuffer.
  buffering,

  /// PCM is being fed to the platform sink.
  playing,

  /// Locally muted/paused. A port may keep its connection and discard input
  /// while paused, so resuming returns to the live edge instead of replaying
  /// stale audio.
  paused,

  /// The listen connection ended (or could not be established). The port has
  /// released its socket and platform sink and can be started again; the
  /// controller is responsible for scheduling the retry.
  disconnected,

  /// The platform playback sink failed. The port has released its resources
  /// and can be started again by an explicit user action.
  error,
}

/// Platform-independent playback seam used by [AudioController].
///
/// Production code uses `PcmPlaybackEngine`; widget and controller tests use a
/// fake implementation that records calls and pushes [status] events.
///
/// Contract:
/// * [status] is a broadcast stream. Subscribe before calling [start].
/// * [start] begins a listen socket at [listenUri] and returns once the
///   attempt has been launched; it does not wait for the first audio frame.
///   Progress arrives as [AudioPlaybackStatus.buffering] then
///   [AudioPlaybackStatus.playing]. A failure to connect is reported as
///   [AudioPlaybackStatus.disconnected] (retryable) and a platform failure
///   as [AudioPlaybackStatus.error].
/// * Calling [start] while a session is active replaces that session.
/// * [stop] tears the session down, emits [AudioPlaybackStatus.idle] and
///   clears the muted flag so the next [start] is audible.
/// * [setMuted] keeps the session alive; muting emits
///   [AudioPlaybackStatus.paused], unmuting re-enters buffering and emits
///   [AudioPlaybackStatus.playing] after the prebuffer is rebuilt.
/// * [dispose] is idempotent and releases everything; no events follow it.
abstract class AudioPlaybackPort {
  /// Starts (or replaces) a listen session for [listenUri].
  Future<void> start(Uri listenUri);

  /// Stops the current session and releases its socket and sink resources.
  Future<void> stop();

  /// Mutes or unmutes local playback without touching the server.
  Future<void> setMuted(bool muted);

  /// Audio currently waiting in the port's own (Dart-side) buffer.
  int get bufferedMillis;

  /// Output lifecycle events; see the class contract for ordering.
  Stream<AudioPlaybackStatus> get status;

  /// Releases all resources. Safe to call more than once.
  Future<void> dispose();
}
