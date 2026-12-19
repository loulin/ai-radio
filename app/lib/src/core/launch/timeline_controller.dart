import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'just_audio_timeline_port.dart';
import 'launch_api.dart';
import 'launch_bootstrap.dart';
import 'timeline_math.dart';
import 'timeline_port.dart';

const String launchFallbackManifestCacheKey =
    'ai_radio_launch_fallback_manifest_v1';

enum TimelinePhase {
  idle,
  loading,
  buffering,
  playing,
  paused,
  reconnecting,
  fallback,
  error,
}

enum TimelineSource { live, fallback }

/// Immutable UI state of the launch timeline player.
@immutable
class TimelineState {
  const TimelineState({
    required this.phase,
    required this.source,
    required this.trackId,
    required this.title,
    required this.caption,
    required this.isAiGenerated,
    required this.durationSec,
    required this.positionSec,
    required this.playerPositionSec,
    required this.nextTitle,
    required this.audioPath,
    required this.scheduleVersion,
    required this.pendingScheduleVersion,
    required this.rttMs,
    required this.serverOffsetMs,
    required this.isMuted,
    required this.volume,
    required this.statusMessage,
    required this.errorMessage,
    required this.isFallbackFromLive,
    required this.reconnectAttempts,
    required this.serverRefreshSignal,
    required this.sleepRemainingSec,
  });

  factory TimelineState.initial() {
    return const TimelineState(
      phase: TimelinePhase.idle,
      source: TimelineSource.live,
      trackId: null,
      title: '',
      caption: '',
      isAiGenerated: true,
      durationSec: 0,
      positionSec: 0,
      playerPositionSec: null,
      nextTitle: '',
      audioPath: '',
      scheduleVersion: 0,
      pendingScheduleVersion: null,
      rttMs: null,
      serverOffsetMs: null,
      isMuted: false,
      volume: 1.0,
      statusMessage: null,
      errorMessage: null,
      isFallbackFromLive: false,
      reconnectAttempts: 0,
      serverRefreshSignal: 0,
      sleepRemainingSec: null,
    );
  }

  final TimelinePhase phase;
  final TimelineSource source;
  final String? trackId;
  final String title;
  final String caption;
  final bool isAiGenerated;
  final double durationSec;
  final double positionSec;

  /// Last position reported by the native audio player itself. Unlike
  /// [positionSec] (which interpolates between events), this only moves when
  /// the real player emits a position update; used for playback diagnostics.
  final double? playerPositionSec;
  final String nextTitle;
  final String audioPath;
  final int scheduleVersion;
  final int? pendingScheduleVersion;
  final int? rttMs;
  final int? serverOffsetMs;
  final bool isMuted;
  final double volume;
  final String? statusMessage;
  final String? errorMessage;
  final bool isFallbackFromLive;
  final int reconnectAttempts;

  /// Incremented whenever the station answers `now` with maintenance /
  /// playback-disabled / feature-disabled. The shell listens to this and asks
  /// the flags controller to revalidate in the background.
  final int serverRefreshSignal;

  /// Whole seconds left on the sleep timer, or null when no timer is set.
  final int? sleepRemainingSec;

  bool get sleepTimerActive => sleepRemainingSec != null;

  bool get hasTrack => trackId != null && title.isNotEmpty;
  bool get isFallback => source == TimelineSource.fallback;
  bool get isPlaying =>
      phase == TimelinePhase.playing || phase == TimelinePhase.fallback;
  bool get isPaused => phase == TimelinePhase.paused;
  bool get isBusy =>
      phase == TimelinePhase.loading ||
      phase == TimelinePhase.buffering ||
      phase == TimelinePhase.reconnecting;
  bool get isError => phase == TimelinePhase.error;
  double get progress => progressFraction(positionSec, durationSec);
  double get safePositionSec =>
      durationSec <= 0 ? 0 : positionSec.clamp(0.0, durationSec).toDouble();
  String get sourceLabel => isFallback ? 'FALLBACK' : 'LIVE';

  TimelineState copyWith({
    TimelinePhase? phase,
    TimelineSource? source,
    Object? trackId = _unset,
    String? title,
    String? caption,
    bool? isAiGenerated,
    double? durationSec,
    double? positionSec,
    Object? playerPositionSec = _unset,
    String? nextTitle,
    String? audioPath,
    int? scheduleVersion,
    Object? pendingScheduleVersion = _unset,
    Object? rttMs = _unset,
    Object? serverOffsetMs = _unset,
    bool? isMuted,
    double? volume,
    Object? statusMessage = _unset,
    Object? errorMessage = _unset,
    bool? isFallbackFromLive,
    int? reconnectAttempts,
    int? serverRefreshSignal,
    Object? sleepRemainingSec = _unset,
  }) {
    return TimelineState(
      phase: phase ?? this.phase,
      source: source ?? this.source,
      trackId: identical(trackId, _unset) ? this.trackId : trackId as String?,
      title: title ?? this.title,
      caption: caption ?? this.caption,
      isAiGenerated: isAiGenerated ?? this.isAiGenerated,
      durationSec: durationSec ?? this.durationSec,
      positionSec: positionSec ?? this.positionSec,
      playerPositionSec: identical(playerPositionSec, _unset)
          ? this.playerPositionSec
          : playerPositionSec as double?,
      nextTitle: nextTitle ?? this.nextTitle,
      audioPath: audioPath ?? this.audioPath,
      scheduleVersion: scheduleVersion ?? this.scheduleVersion,
      pendingScheduleVersion: identical(pendingScheduleVersion, _unset)
          ? this.pendingScheduleVersion
          : pendingScheduleVersion as int?,
      rttMs: identical(rttMs, _unset) ? this.rttMs : rttMs as int?,
      serverOffsetMs: identical(serverOffsetMs, _unset)
          ? this.serverOffsetMs
          : serverOffsetMs as int?,
      isMuted: isMuted ?? this.isMuted,
      volume: volume ?? this.volume,
      statusMessage: identical(statusMessage, _unset)
          ? this.statusMessage
          : statusMessage as String?,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
      isFallbackFromLive: isFallbackFromLive ?? this.isFallbackFromLive,
      reconnectAttempts: reconnectAttempts ?? this.reconnectAttempts,
      serverRefreshSignal: serverRefreshSignal ?? this.serverRefreshSignal,
      sleepRemainingSec: identical(sleepRemainingSec, _unset)
          ? this.sleepRemainingSec
          : sleepRemainingSec as int?,
    );
  }
}

const Object _unset = Object();

/// Audio port provider; tests override this with a deterministic fake.
final timelineAudioPortProvider = Provider<TimelineAudioPort>((Ref ref) {
  final JustAudioTimelinePort port = JustAudioTimelinePort();
  ref.onDispose(port.dispose);
  return port;
});

/// Monotonic milliseconds used for timeline anchoring. Unit tests that drive
/// fake timers override this with their fake clock.
final timelineMonotonicMsProvider = Provider<int Function()>((Ref ref) {
  final Stopwatch stopwatch = Stopwatch()..start();
  ref.onDispose(stopwatch.stop);
  return () => stopwatch.elapsedMilliseconds;
});

final timelineControllerProvider =
    NotifierProvider<TimelineController, TimelineState>(TimelineController.new);

/// Owns HTTP-timeline playback for the lean launch client.
///
/// Live playback:
/// 1. `GET /v1/station/now` is measured with a monotonic RTT sample.
/// 2. The CDN URL is loaded, seeked to the calculated track offset and played.
/// 3. A 250 ms ticker advances position from the local anchor while actual
///    player positions re-anchor it; progress is displayed from the audio
///    port's real positions.
/// 4. Every 15 s `now` is polled; mid-track polls never restart audio and
///    only remember a pending schedule version. A changed track switches or
///    seeks at the boundary.
/// 5. Stalls/errors refetch `now` and reseek; after two failures the client
///    plays the fallback playlist from memory/SharedPreferences/network.
class TimelineController extends Notifier<TimelineState> {
  static const Duration tickInterval = Duration(milliseconds: 250);
  static const Duration pollInterval = Duration(seconds: 15);
  static const Duration stallTimeout = Duration(milliseconds: 7000);
  static const Duration fallbackFetchTimeout = Duration(milliseconds: 2800);
  static const int maxLiveConnectAttempts = 2;
  static const int maxPollFailures = 2;
  static const Duration sleepFadeWindow = Duration(seconds: 30);

  int Function() _monoClock = () => 0;

  Timer? _ticker;
  Timer? _pollTimer;
  Timer? _pollRetryTimer;
  Timer? _boundaryTimer;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;
  StreamSubscription<TimelineAudioEvent>? _eventSub;

  LaunchBootstrap? _bootstrap;
  LaunchApi? _api;
  TimelineAudioPort? _port;
  FallbackManifest? _fallbackManifestMemory;

  ServerClock _clock = const ServerClock.unsynced();
  int? _serverOffsetMs;

  bool _disposed = false;
  bool _started = false;
  bool _bound = false;

  String? _currentTrackId;
  int _scheduleVersion = 0;
  StationNow? _pendingNow;
  double _durationSec = 0;
  TimelineSource _source = TimelineSource.live;

  // Local playback anchor: position = anchorPosition + elapsed monotonic time.
  double _anchorPositionSec = 0;
  int _anchorMonoMs = 0;
  bool _playingFlag = false;
  bool _pausedByUser = false;

  bool _loadingTrack = false;
  bool _boundaryInFlight = false;
  bool _pollInFlight = false;
  bool _recoveringLive = false;
  bool _recoveringFallback = false;

  int _pollFailures = 0;
  bool _sawPortPosition = false;
  int _lastPortMoveMonoMs = 0;
  bool _appForeground = true;

  bool _muted = false;
  double _volume = 1.0;

  // Sleep timer: remaining time is derived from the monotonic stopwatch so a
  // suspended isolate catches up correctly when it wakes. The last 30 seconds
  // fade the port volume; expiry pauses and holds (no auto-rejoin).
  int? _sleepDeadlineMonoMs;
  double _sleepFadeFactor = 1.0;
  bool _sleepHoldPaused = false;

  @override
  TimelineState build() {
    _monoClock = ref.read(timelineMonotonicMsProvider);
    ref.onDispose(_cleanup);
    return TimelineState.initial();
  }

  // -------------------------------------------------------------------------
  // Lifecycle
  // -------------------------------------------------------------------------

  int _monoNow() => _monoClock();
  int _wallNow() => DateTime.now().millisecondsSinceEpoch;
  int _serverNowMs() =>
      _clock.serverNowMs(monotonicNowMs: _monoNow(), wallNowMs: _wallNow());
  double _effectiveVolume() => (_muted ? 0.0 : _volume) * _sleepFadeFactor;

  /// True while playback is intentionally held paused (manual Pause, external
  /// audio pause, or sleep expiry). Async work started before that pause must
  /// re-check this after every await and must not load/start audio or replace
  /// the paused state.
  bool get _pauseLatched =>
      _pausedByUser || _sleepHoldPaused || state.phase == TimelinePhase.paused;

  void _cleanup() {
    _disposed = true;
    _started = false;
    _ticker?.cancel();
    _pollTimer?.cancel();
    _pollRetryTimer?.cancel();
    _boundaryTimer?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _eventSub?.cancel();
    _ticker = null;
    _pollTimer = null;
    _pollRetryTimer = null;
    _boundaryTimer = null;
    _positionSub = null;
    _durationSub = null;
    _eventSub = null;
    final TimelineAudioPort? port = _port;
    if (port != null) {
      unawaited(port.pause().then((_) {}, onError: (Object _) {}));
    }
  }

  void _bindPort() {
    if (_bound) return;
    _bound = true;
    final TimelineAudioPort port = _port!;
    _positionSub = port.positionStream.listen(
      _onPortPosition,
      onError: (Object _) => _handlePlaybackIssue(),
    );
    _durationSub = port.durationStream.listen((Duration _) {
      // Metadata duration is authoritative for the timeline; player duration
      // events are observed only to keep the stream warm.
    });
    _eventSub = port.eventStream.listen(
      _onPortEvent,
      onError: (Object _) => _handlePlaybackIssue(),
    );
  }

  /// Starts loading the live station. Safe to call more than once.
  Future<void> start() async {
    if (_disposed) return;
    if (_started &&
        state.phase != TimelinePhase.idle &&
        state.phase != TimelinePhase.error) {
      return;
    }
    _started = true;
    _resetRuntimeForNewStart();

    _ticker?.cancel();
    _ticker = Timer.periodic(tickInterval, (_) => _onTick());
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(pollInterval, (_) => _onPollTimer());

    state = TimelineState.initial().copyWith(
      phase: TimelinePhase.loading,
      source: TimelineSource.live,
      volume: _volume,
      isMuted: _muted,
      statusMessage: 'Tuning in to Midnight FM…',
    );

    try {
      final BootstrapResolution resolution = await ref.read(
        launchBootstrapControllerProvider.future,
      );
      final LaunchApi api = await ref.read(launchApiProvider.future);
      if (_disposed) return;
      _bootstrap = resolution.bootstrap;
      _api = api;
      _port ??= ref.read(timelineAudioPortProvider);
      _bindPort();
      await _connectLive();
    } catch (_) {
      if (_disposed || _pauseLatched) return;
      await _enterFallback('The live signal is unavailable.');
    }
  }

  /// Retries after an error state without re-subscribing the audio port.
  Future<void> retry() async {
    if (_disposed) return;
    if (!_started || _api == null || _bootstrap == null) {
      _started = false;
      await start();
      return;
    }
    _resetRuntimeForNewStart();
    state = TimelineState.initial().copyWith(
      phase: TimelinePhase.loading,
      source: TimelineSource.live,
      volume: _volume,
      isMuted: _muted,
      statusMessage: 'Tuning in to Midnight FM…',
    );
    await _connectLive();
  }

  void _resetRuntimeForNewStart() {
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    _sleepHoldPaused = false;
    if (_sleepDeadlineMonoMs == null) _sleepFadeFactor = 1.0;
    _currentTrackId = null;
    _scheduleVersion = 0;
    _pendingNow = null;
    _source = TimelineSource.live;
    _durationSec = 0;
    _anchorPositionSec = 0;
    _anchorMonoMs = _monoNow();
    _playingFlag = false;
    _pausedByUser = false;
    _loadingTrack = false;
    _boundaryInFlight = false;
    _pollInFlight = false;
    _recoveringLive = false;
    _recoveringFallback = false;
    _pollFailures = 0;
    _sawPortPosition = false;
    _lastPortMoveMonoMs = _monoNow();
    _clock = const ServerClock.unsynced();
    _serverOffsetMs = null;
    _pollRetryTimer?.cancel();
    _pollRetryTimer = null;
  }

  void _setClock(StationNow now, int requestMono, int responseMono) {
    _clock = ServerClock.fromSample(
      serverTimeMs: now.serverTimeMs,
      requestMonotonicMs: requestMono,
      responseMonotonicMs: responseMono,
    );
    _serverOffsetMs = _clock.serverTimeAtAnchorMs - _wallNow();
  }

  // -------------------------------------------------------------------------
  // Sleep timer
  // -------------------------------------------------------------------------

  /// Sets (or clears with null) the sleep timer.
  ///
  /// The last [sleepFadeWindow] seconds fade the local output to silence,
  /// then playback pauses and stays paused until the listener presses play
  /// again. A manual play after expiry rejoins live and restores volume.
  Future<void> setSleepTimer(Duration? duration) async {
    if (_disposed) return;
    if (duration == null || duration <= Duration.zero) {
      _sleepDeadlineMonoMs = null;
      _sleepFadeFactor = 1.0;
      if (state.sleepRemainingSec != null) {
        state = state.copyWith(sleepRemainingSec: null);
      }
      await _applyVolume();
      return;
    }
    _sleepDeadlineMonoMs = _monoNow() + duration.inMilliseconds;
    _sleepHoldPaused = false;
    _sleepFadeFactor = _sleepFadeForRemainingMs(duration.inMilliseconds);
    state = state.copyWith(
      sleepRemainingSec: _ceilSeconds(duration.inMilliseconds),
    );
    await _applyVolume();
  }

  double _sleepFadeForRemainingMs(int remainingMs) {
    if (remainingMs <= 0) return 0;
    if (remainingMs >= sleepFadeWindow.inMilliseconds) return 1.0;
    return remainingMs / sleepFadeWindow.inMilliseconds;
  }

  int _ceilSeconds(int ms) => (ms / 1000).ceil();

  Future<void> _applyVolume() async {
    try {
      await _port?.setVolume(_effectiveVolume());
    } catch (_) {
      // Volume changes are best-effort.
    }
  }

  Future<void> _pausePortQuietly(TimelineAudioPort port) async {
    try {
      await port.pause();
    } catch (_) {
      // Local paused state is authoritative even if the port is unavailable.
    }
  }

  void _enterPlaybackError(String message) {
    _playingFlag = false;
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    state = state.copyWith(
      phase: TimelinePhase.error,
      statusMessage: null,
      errorMessage: message,
    );
  }

  void _updateSleepTimer() {
    final int? deadline = _sleepDeadlineMonoMs;
    if (deadline == null) return;
    final int remainingMs = deadline - _monoNow();
    if (remainingMs <= 0) {
      unawaited(_expireSleepTimer());
      return;
    }
    final double factor = _sleepFadeForRemainingMs(remainingMs);
    if ((factor - _sleepFadeFactor).abs() >= 0.005) {
      _sleepFadeFactor = factor;
      unawaited(_applyVolume());
    }
    final int remainingSec = _ceilSeconds(remainingMs);
    if (state.sleepRemainingSec != remainingSec) {
      state = state.copyWith(sleepRemainingSec: remainingSec);
    }
  }

  Future<void> _expireSleepTimer() async {
    if (_sleepDeadlineMonoMs == null) return;
    _sleepDeadlineMonoMs = null;
    _sleepFadeFactor = 0.0;
    _sleepHoldPaused = true;
    _pausedByUser = true;
    final double position = _currentPositionSec();
    _playingFlag = false;
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    await _applyVolume();
    if (_disposed) return;
    if (state.hasTrack && state.phase != TimelinePhase.error) {
      state = state.copyWith(
        phase: TimelinePhase.paused,
        positionSec: position,
        sleepRemainingSec: null,
      );
    } else if (state.sleepRemainingSec != null) {
      state = state.copyWith(sleepRemainingSec: null);
    }
    try {
      await _port?.pause();
    } catch (_) {
      // The timer still ends locally even if the port is unavailable.
    }
  }

  // -------------------------------------------------------------------------
  // Live timeline
  // -------------------------------------------------------------------------

  Future<StationNow> _fetchTimedNow() async {
    final int t0 = _monoNow();
    final StationNow now = await _api!.fetchNow();
    final int t1 = _monoNow();
    _setClock(now, t0, t1);
    return now;
  }

  double _liveOffsetFor(StationNow now, int monoNow) {
    return timelinePositionSec(
      serverNowMs: _clock.serverNowMs(
        monotonicNowMs: monoNow,
        wallNowMs: _wallNow(),
      ),
      startedAtMs: now.startedAtMs,
      durationSec: now.track.durationSec,
    );
  }

  Future<void> _connectLive() async {
    for (int attempt = 0; attempt < maxLiveConnectAttempts; attempt++) {
      try {
        final StationNow now = await _fetchTimedNow();
        if (_disposed || _pauseLatched) return;
        _pollFailures = 0;
        await _startLiveSegment(
          now,
          offsetSec: _liveOffsetFor(now, _monoNow()),
        );
        return;
      } on LaunchApiException catch (error) {
        if (_disposed || _pauseLatched) return;
        if (_isServerGateError(error)) {
          await _handleServerGateError(error);
          return;
        }
      } catch (_) {
        if (_disposed || _pauseLatched) return;
      }
      if (attempt + 1 < maxLiveConnectAttempts) {
        if (_disposed || _pauseLatched) return;
        state = state.copyWith(
          phase: TimelinePhase.reconnecting,
          reconnectAttempts: attempt + 1,
          statusMessage: 'Tuning in to the live signal…',
        );
        await Future<void>.delayed(const Duration(milliseconds: 350));
        if (_disposed || _pauseLatched) return;
      }
    }
    if (_disposed || _pauseLatched) return;
    await _enterFallback('The live signal is unavailable.');
  }

  bool _isServerGateError(LaunchApiException error) {
    return error.isMaintenance ||
        error.isPlaybackDisabled ||
        error.isFeatureDisabled ||
        error.statusCode == 403 ||
        error.statusCode == 503;
  }

  String _serverGateErrorMessage(LaunchApiException error) {
    if (error.isMaintenance) {
      return "The station is taking a short break. We'll try again shortly.";
    }
    return "Playback is paused for a moment. We'll try again shortly.";
  }

  /// Stops local audio and shows the calm error state for a server-side gate
  /// (maintenance, playback disabled, feature disabled). Also nudges the
  /// shell to revalidate flags so a dynamic gate can appear or clear.
  Future<void> _handleServerGateError(LaunchApiException error) async {
    try {
      await _port?.pause();
    } catch (_) {
      // Pausing local audio is best-effort.
    }
    if (_disposed || _pauseLatched) return;
    _playingFlag = false;
    _pollFailures = 0;
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    state = state.copyWith(
      phase: TimelinePhase.error,
      source: _source,
      statusMessage: null,
      errorMessage: _serverGateErrorMessage(error),
      serverRefreshSignal: state.serverRefreshSignal + 1,
    );
  }

  /// Loads [now]'s track from the CDN, seeks to [offsetSec] and plays it.
  Future<void> _startLiveSegment(
    StationNow now, {
    required double offsetSec,
  }) async {
    if (_disposed || _pauseLatched) return;
    final TimelineAudioPort port = _port!;
    final LaunchBootstrap bootstrap = _bootstrap!;
    final String url = bootstrap.cdnUrlFor(now.track.audioPath).toString();
    final double clamped = clampSeekSec(offsetSec, now.track.durationSec);

    _loadingTrack = true;
    _playingFlag = false;
    _currentTrackId = now.track.id;
    _scheduleVersion = now.scheduleVersion;
    _pendingNow = null;
    _source = TimelineSource.live;
    _durationSec = now.track.durationSec;
    _anchorPositionSec = clamped;
    _anchorMonoMs = _monoNow();
    _sawPortPosition = false;
    _lastPortMoveMonoMs = _monoNow();

    state = state.copyWith(
      phase: TimelinePhase.buffering,
      source: TimelineSource.live,
      trackId: now.track.id,
      title: now.track.title,
      caption: now.track.caption,
      isAiGenerated: now.track.isAiGenerated,
      durationSec: now.track.durationSec,
      positionSec: clamped,
      playerPositionSec: null,
      nextTitle: now.nextTrack?.title ?? '',
      audioPath: now.track.audioPath,
      scheduleVersion: now.scheduleVersion,
      pendingScheduleVersion: null,
      rttMs: _clock.rttMs,
      serverOffsetMs: _serverOffsetMs,
      statusMessage: null,
      errorMessage: null,
      isFallbackFromLive: false,
      reconnectAttempts: 0,
    );

    try {
      await port.load(url, volume: _effectiveVolume());
      if (_disposed || _currentTrackId != now.track.id) return;
      if (_pauseLatched) {
        await _pausePortQuietly(port);
        return;
      }
      if (clamped > 0) {
        await port.seek(Duration(milliseconds: (clamped * 1000).round()));
        if (_disposed || _currentTrackId != now.track.id) return;
        if (_pauseLatched) {
          await _pausePortQuietly(port);
          return;
        }
      }
      _anchorPositionSec = clamped;
      _anchorMonoMs = _monoNow();
      if (_pauseLatched) return;
      await port.play();
      if (_disposed || _currentTrackId != now.track.id) return;
      if (_pauseLatched) {
        await _pausePortQuietly(port);
        return;
      }
      _playingFlag = true;
      _sawPortPosition = false;
      _lastPortMoveMonoMs = _monoNow();
      state = state.copyWith(
        phase: TimelinePhase.playing,
        positionSec: clamped,
        statusMessage: null,
      );
      _scheduleBoundaryTimer();
    } catch (_) {
      await _pausePortQuietly(port);
      if (_disposed || _pauseLatched) return;
      _enterPlaybackError(
        'Playback is unavailable right now. Check your connection and try again.',
      );
      rethrow;
    } finally {
      _loadingTrack = false;
    }
  }

  Future<void> _pollNow() async {
    if (_disposed ||
        _pollInFlight ||
        _boundaryInFlight ||
        _recoveringLive ||
        _loadingTrack ||
        _api == null ||
        _source != TimelineSource.live ||
        _pauseLatched) {
      return;
    }
    final String? currentId = _currentTrackId;
    if (currentId == null) return;
    _pollInFlight = true;
    try {
      final StationNow now = await _fetchTimedNow();
      if (_disposed ||
          _source != TimelineSource.live ||
          _currentTrackId != currentId ||
          _pauseLatched) {
        return;
      }
      _pollFailures = 0;
      final TimelineDecision decision = decideTimelineUpdate(
        currentTrackId: currentId,
        currentScheduleVersion: _scheduleVersion,
        localPositionSec: _currentPositionSec(),
        localDurationSec: _durationSec,
        incoming: now,
      );
      if (decision.switchesTrack) {
        // The station already crossed into a new segment: switch/seek to it.
        final double offset = _liveOffsetFor(now, _monoNow());
        await _startLiveSegment(now, offsetSec: offset);
      } else {
        // Mid-track: never restart audio; only remember the next details and
        // the pending schedule version for the boundary.
        _pendingNow = now;
        state = state.copyWith(
          nextTitle: now.nextTrack?.title ?? state.nextTitle,
          pendingScheduleVersion: decision.pendingScheduleVersion,
          rttMs: _clock.rttMs,
          serverOffsetMs: _serverOffsetMs,
        );
      }
    } on LaunchApiException catch (error) {
      if (_disposed || _source != TimelineSource.live || _pauseLatched) {
        return;
      }
      if (_isServerGateError(error)) {
        await _handleServerGateError(error);
        return;
      }
      _pollFailures++;
      if (_pollFailures >= maxPollFailures) {
        await _enterFallback('The live timeline is unreachable.');
      } else {
        _schedulePollRetry();
      }
    } catch (_) {
      if (_disposed || _source != TimelineSource.live || _pauseLatched) {
        return;
      }
      _pollFailures++;
      if (_pollFailures >= maxPollFailures) {
        await _enterFallback('The live timeline is unreachable.');
      } else {
        _schedulePollRetry();
      }
    } finally {
      _pollInFlight = false;
    }
  }

  void _schedulePollRetry() {
    _pollRetryTimer?.cancel();
    _pollRetryTimer = Timer(const Duration(milliseconds: 900), () {
      if (_disposed) return;
      if (_source == TimelineSource.live &&
          _pollFailures > 0 &&
          _pollFailures < maxPollFailures &&
          state.phase != TimelinePhase.error) {
        _pollNow();
      }
    });
  }

  void _onPollTimer() {
    if (_disposed) return;
    if (_pauseLatched) return;
    if (_source == TimelineSource.fallback) {
      _attemptLiveRecovery();
      return;
    }
    if (_api == null) return;
    if (state.phase == TimelinePhase.error) {
      // Calm auto-retry: keep trying softly at the regular poll cadence.
      if (!_loadingTrack &&
          !_recoveringLive &&
          !_recoveringFallback &&
          !_boundaryInFlight) {
        unawaited(retry());
      }
      return;
    }
    _pollNow();
  }

  // -------------------------------------------------------------------------
  // Boundary handling / schedule version application
  // -------------------------------------------------------------------------

  void _onTick() {
    if (_disposed) return;
    _updateSleepTimer();
    if (!_playingFlag || _loadingTrack) return;
    final double next = _currentPositionSec();
    if ((next - state.positionSec).abs() >= 0.04 && _durationSec > 0) {
      state = state.copyWith(positionSec: next);
    }
    if (!_playingFlag || _boundaryInFlight) return;
    if (_durationSec > 0 &&
        isAtTrackBoundary(next, _durationSec, toleranceSec: 0.12)) {
      _handleBoundary(fromCompletion: false);
      return;
    }
    // Stall watchdog: in the foreground, while expected to play, the real
    // player must report position movement. While backgrounded the platform
    // may stop delivering position-stream ticks even though audio is still
    // playing (iOS lock screen), so this heuristic is suspended; native error /
    // completion events and the boundary timer still drive recovery.
    if (_appForeground &&
        _sawPortPosition &&
        _monoNow() - _lastPortMoveMonoMs > stallTimeout.inMilliseconds) {
      _lastPortMoveMonoMs = _monoNow();
      _handlePlaybackIssue();
    }
  }

  /// Schedules a one-shot boundary wake-up so the next segment does not
  /// depend solely on the 250 ms ticker while the app is backgrounded. The
  /// native completion event and the ticker remain as fallbacks.
  void _scheduleBoundaryTimer() {
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    if (_disposed || !_playingFlag || _loadingTrack || _durationSec <= 0) {
      return;
    }
    final double remaining = _durationSec - _currentPositionSec();
    if (remaining <= 0) return;
    _boundaryTimer = Timer(
      Duration(milliseconds: (remaining * 1000).round() + 60),
      () {
        if (_disposed || !_playingFlag || _loadingTrack) return;
        _handleBoundary(fromCompletion: true);
      },
    );
  }

  Future<void> _handleBoundary({required bool fromCompletion}) async {
    if (_boundaryInFlight ||
        _disposed ||
        _pauseLatched ||
        _port == null ||
        _currentTrackId == null) {
      return;
    }
    if (!_playingFlag &&
        state.phase != TimelinePhase.playing &&
        state.phase != TimelinePhase.fallback) {
      return;
    }
    final double position = _currentPositionSec();
    if (fromCompletion) {
      if (_durationSec > 0 && position < _durationSec - 2.0) return;
    } else if (!isAtTrackBoundary(position, _durationSec, toleranceSec: 0.2)) {
      return;
    }

    _boundaryInFlight = true;
    final String? finishedTrackId = _currentTrackId;
    try {
      if (_source == TimelineSource.fallback) {
        _playingFlag = false;
        await _advanceFallback();
        return;
      }

      // Live: prefer a snapshot already polled for the next segment; otherwise
      // fetch a fresh `now`. The new schedule version is applied only here.
      final StationNow? pending = selectBoundarySegment(
        currentTrackId: finishedTrackId ?? '',
        pendingNow: _pendingNow,
      );
      if (pending != null) {
        _playingFlag = false;
        await _startLiveSegment(
          pending,
          offsetSec: _liveOffsetFor(pending, _monoNow()),
        );
        return;
      }

      _playingFlag = false;
      state = state.copyWith(
        phase: TimelinePhase.buffering,
        positionSec: _durationSec,
        statusMessage: null,
      );
      for (int attempt = 0; attempt < 3; attempt++) {
        try {
          final StationNow now = await _fetchTimedNow();
          if (_disposed || _pauseLatched) return;
          if (now.track.id != finishedTrackId) {
            await _startLiveSegment(
              now,
              offsetSec: _liveOffsetFor(now, _monoNow()),
            );
            return;
          }
        } catch (_) {
          break;
        }
        if (attempt < 2) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
          if (_disposed || _pauseLatched) return;
        }
      }
      if (_disposed || _pauseLatched) return;
      await _enterFallback(
        'Could not load the next track from the live signal.',
      );
    } catch (_) {
      if (_disposed || _pauseLatched) return;
      await _recoverLivePlayback();
    } finally {
      _boundaryInFlight = false;
    }
  }

  // -------------------------------------------------------------------------
  // Fallback playlist
  // -------------------------------------------------------------------------

  Future<void> _enterFallback(String reason) async {
    if (_disposed || _pauseLatched) return;
    _source = TimelineSource.fallback;
    _pendingNow = null;
    _playingFlag = false;
    _loadingTrack = false;
    state = state.copyWith(
      phase: TimelinePhase.loading,
      source: TimelineSource.fallback,
      statusMessage: 'Live signal unavailable — playing the backup playlist…',
      errorMessage: null,
      isFallbackFromLive: true,
      pendingScheduleVersion: null,
    );
    final FallbackManifest? manifest = await _loadFallbackManifest();
    if (_disposed || _pauseLatched) return;
    if (manifest == null) {
      state = state.copyWith(
        phase: TimelinePhase.error,
        source: TimelineSource.fallback,
        statusMessage: null,
        errorMessage:
            'Playback is unavailable right now. Check your connection and try again.',
      );
      return;
    }
    _fallbackManifestMemory = manifest;
    try {
      await _startFallbackFromClock(reason: reason);
    } catch (_) {
      if (_disposed || _pauseLatched) return;
      _enterPlaybackError(
        'Playback is unavailable right now. Check your connection and try again.',
      );
    }
  }

  Future<FallbackManifest?> _loadFallbackManifest() async {
    final FallbackManifest? memory = _fallbackManifestMemory;
    if (memory != null) return memory;

    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(launchFallbackManifestCacheKey);
      if (raw != null && raw.isNotEmpty) {
        final FallbackManifest parsed = FallbackManifest.parse(jsonDecode(raw));
        _fallbackManifestMemory = parsed;
        return parsed;
      }
    } catch (_) {
      // Corrupt cache: fall through to the network copy.
    }

    final LaunchApi? api = _api;
    final LaunchBootstrap? bootstrap = _bootstrap;
    if (api == null || bootstrap == null) return null;
    try {
      final LaunchHttpResponse response = await api.transport
          .send(
            LaunchHttpRequest(
              method: 'GET',
              uri: bootstrap.fallbackPlaylistUrl,
              headers: const <String, String>{'Accept': 'application/json'},
            ),
          )
          .timeout(fallbackFetchTimeout);
      if (response.statusCode != 200 || response.json == null) return null;
      final FallbackManifest manifest = FallbackManifest.parse(response.json);
      _fallbackManifestMemory = manifest;
      try {
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          launchFallbackManifestCacheKey,
          jsonEncode(response.json),
        );
      } catch (_) {
        // Cache write is best-effort.
      }
      return manifest;
    } catch (_) {
      return null;
    }
  }

  Future<void> _startFallbackFromClock({String? reason}) async {
    if (_disposed || _pauseLatched) return;
    final FallbackManifest? manifest = _fallbackManifestMemory;
    if (manifest == null) return;
    FallbackCursor? cursor = manifest.cursorAt(_serverNowMs());
    if (cursor == null) {
      state = state.copyWith(
        phase: TimelinePhase.error,
        source: TimelineSource.fallback,
        statusMessage: null,
        errorMessage: 'Playback is unavailable right now. Please try again.',
      );
      return;
    }
    if (cursor.inGap && cursor.gapRemainingMs > 0) {
      state = state.copyWith(
        phase: TimelinePhase.buffering,
        source: TimelineSource.fallback,
        statusMessage: 'Backup playlist up next…',
      );
      await Future<void>.delayed(
        Duration(milliseconds: cursor.gapRemainingMs + 20),
      );
      if (_disposed || _pauseLatched) return;
      cursor = manifest.cursorAt(_serverNowMs());
      if (cursor == null) return;
    }
    await _playFallbackCursor(manifest, cursor, reason: reason);
  }

  Future<void> _playFallbackCursor(
    FallbackManifest manifest,
    FallbackCursor cursor, {
    String? reason,
  }) async {
    if (_disposed || _pauseLatched) return;
    final TimelineAudioPort port = _port!;
    final LaunchBootstrap bootstrap = _bootstrap!;
    final String url = bootstrap.cdnUrlFor(cursor.track.audioPath).toString();
    final double offset = clampSeekSec(
      cursor.offsetSec,
      cursor.track.durationSec,
    );

    _loadingTrack = true;
    _playingFlag = false;
    _source = TimelineSource.fallback;
    _currentTrackId = cursor.track.id;
    _scheduleVersion = manifest.scheduleVersion;
    _pendingNow = null;
    _durationSec = cursor.track.durationSec;
    _anchorPositionSec = offset;
    _anchorMonoMs = _monoNow();
    _sawPortPosition = false;
    _lastPortMoveMonoMs = _monoNow();

    state = state.copyWith(
      phase: TimelinePhase.buffering,
      source: TimelineSource.fallback,
      trackId: cursor.track.id,
      title: cursor.track.title,
      caption: cursor.track.caption,
      isAiGenerated: cursor.track.isAiGenerated,
      durationSec: cursor.track.durationSec,
      positionSec: offset,
      playerPositionSec: null,
      nextTitle: cursor.nextTrack.title,
      audioPath: cursor.track.audioPath,
      scheduleVersion: manifest.scheduleVersion,
      pendingScheduleVersion: null,
      rttMs: _clock.rttMs,
      serverOffsetMs: _serverOffsetMs,
      statusMessage: 'Live signal unavailable — playing the backup playlist.',
      errorMessage: null,
      isFallbackFromLive: true,
    );

    try {
      await port.load(url, volume: _effectiveVolume());
      if (_disposed || _source != TimelineSource.fallback) return;
      if (_pauseLatched) {
        await _pausePortQuietly(port);
        return;
      }
      if (offset > 0) {
        await port.seek(Duration(milliseconds: (offset * 1000).round()));
        if (_disposed || _source != TimelineSource.fallback) return;
        if (_pauseLatched) {
          await _pausePortQuietly(port);
          return;
        }
      }
      _anchorPositionSec = offset;
      _anchorMonoMs = _monoNow();
      if (_pauseLatched) return;
      await port.play();
      if (_disposed || _source != TimelineSource.fallback) return;
      if (_pauseLatched) {
        await _pausePortQuietly(port);
        return;
      }
      _playingFlag = true;
      _sawPortPosition = false;
      _lastPortMoveMonoMs = _monoNow();
      state = state.copyWith(
        phase: TimelinePhase.fallback,
        positionSec: offset,
        statusMessage: 'Live signal unavailable — playing the backup playlist.',
      );
      _scheduleBoundaryTimer();
    } catch (_) {
      await _pausePortQuietly(port);
      if (_disposed || _pauseLatched) return;
      _enterPlaybackError(
        'Playback is unavailable right now. Check your connection and try again.',
      );
      rethrow;
    } finally {
      _loadingTrack = false;
    }
  }

  Future<void> _advanceFallback() async {
    if (_disposed || _pauseLatched) return;
    final FallbackManifest? manifest = _fallbackManifestMemory;
    if (manifest == null) {
      await _enterFallback('Refreshing the backup playlist.');
      return;
    }
    FallbackCursor? cursor = manifest.cursorAt(_serverNowMs());
    if (cursor == null) {
      state = state.copyWith(
        phase: TimelinePhase.error,
        source: TimelineSource.fallback,
        errorMessage: 'Playback is unavailable right now. Please try again.',
      );
      return;
    }
    if (cursor.inGap && cursor.gapRemainingMs > 0) {
      state = state.copyWith(phase: TimelinePhase.buffering);
      await Future<void>.delayed(
        Duration(milliseconds: cursor.gapRemainingMs + 20),
      );
      if (_disposed || _pauseLatched) return;
      cursor = manifest.cursorAt(_serverNowMs());
      if (cursor == null) return;
    }
    await _playFallbackCursor(manifest, cursor);
  }

  Future<void> _attemptLiveRecovery() async {
    if (_disposed ||
        _pauseLatched ||
        _recoveringLive ||
        _api == null ||
        _loadingTrack) {
      return;
    }
    _recoveringLive = true;
    try {
      final StationNow now = await _fetchTimedNow();
      if (_disposed || _pauseLatched) return;
      _pollFailures = 0;
      await _startLiveSegment(now, offsetSec: _liveOffsetFor(now, _monoNow()));
    } on LaunchApiException catch (error) {
      if (!_disposed && !_pauseLatched && _isServerGateError(error)) {
        // Keep playing the backup playlist, but let the shell revalidate
        // flags so a maintenance gate or flag change can surface.
        state = state.copyWith(
          serverRefreshSignal: state.serverRefreshSignal + 1,
        );
      }
    } catch (_) {
      // Stay on the backup playlist until the next poll.
    } finally {
      _recoveringLive = false;
    }
  }

  // -------------------------------------------------------------------------
  // Error / stall recovery
  // -------------------------------------------------------------------------

  void _handlePlaybackIssue() {
    if (_disposed ||
        _loadingTrack ||
        _recoveringLive ||
        _recoveringFallback ||
        _pauseLatched ||
        !(state.isPlaying || state.isBusy)) {
      return;
    }
    if (_source == TimelineSource.live) {
      unawaited(_recoverLivePlayback());
    } else {
      unawaited(_recoverFallbackPlayback());
    }
  }

  Future<void> _recoverLivePlayback() async {
    if (_disposed || _pauseLatched || _recoveringLive || _api == null) return;
    _recoveringLive = true;
    _playingFlag = false;
    _lastPortMoveMonoMs = _monoNow();
    state = state.copyWith(
      phase: TimelinePhase.reconnecting,
      reconnectAttempts: 1,
      statusMessage: 'Signal interrupted — reconnecting…',
      errorMessage: null,
    );
    try {
      for (int attempt = 0; attempt < maxLiveConnectAttempts; attempt++) {
        if (_disposed || _pauseLatched) return;
        if (attempt > 0) {
          state = state.copyWith(reconnectAttempts: attempt + 1);
          await Future<void>.delayed(const Duration(milliseconds: 500));
          if (_disposed || _pauseLatched) return;
        }
        try {
          final StationNow now = await _fetchTimedNow();
          if (_disposed || _pauseLatched) return;
          _pollFailures = 0;
          await _startLiveSegment(
            now,
            offsetSec: _liveOffsetFor(now, _monoNow()),
          );
          return;
        } on LaunchApiException catch (error) {
          if (_disposed || _pauseLatched) return;
          if (_isServerGateError(error)) {
            await _handleServerGateError(error);
            return;
          }
          // Try again, then fall back.
        } catch (_) {
          // Try again, then fall back.
        }
      }
      if (_disposed || _pauseLatched) return;
      await _enterFallback('The live stream could not be recovered.');
    } finally {
      _recoveringLive = false;
    }
  }

  Future<void> _recoverFallbackPlayback() async {
    if (_disposed || _pauseLatched || _recoveringFallback) return;
    _recoveringFallback = true;
    _playingFlag = false;
    _lastPortMoveMonoMs = _monoNow();
    state = state.copyWith(
      phase: TimelinePhase.reconnecting,
      statusMessage: 'Backup stream interrupted — reloading…',
    );
    try {
      final FallbackManifest? manifest = await _loadFallbackManifest();
      if (_disposed || _pauseLatched) return;
      if (manifest == null) {
        state = state.copyWith(
          phase: TimelinePhase.error,
          source: TimelineSource.fallback,
          statusMessage: null,
          errorMessage:
              'Playback is unavailable right now. Check your connection and try again.',
        );
        return;
      }
      _fallbackManifestMemory = manifest;
      await _startFallbackFromClock();
    } catch (_) {
      if (_disposed || _pauseLatched) return;
      state = state.copyWith(
        phase: TimelinePhase.error,
        source: TimelineSource.fallback,
        statusMessage: null,
        errorMessage:
            'Playback is unavailable right now. Check your connection and try again.',
      );
    } finally {
      _recoveringFallback = false;
    }
  }

  // -------------------------------------------------------------------------
  // Port callbacks
  // -------------------------------------------------------------------------

  void _onPortPosition(Duration position) {
    if (_disposed || !_playingFlag || _loadingTrack) return;
    final int mono = _monoNow();
    _sawPortPosition = true;
    _lastPortMoveMonoMs = mono;
    if (_durationSec <= 0) return;
    final double posSec = (position.inMilliseconds / 1000.0)
        .clamp(0.0, _durationSec)
        .toDouble();
    _anchorPositionSec = posSec;
    _anchorMonoMs = mono;
    if ((state.positionSec - posSec).abs() >= 0.04 ||
        state.playerPositionSec != posSec) {
      state = state.copyWith(positionSec: posSec, playerPositionSec: posSec);
    }
  }

  void _onPortEvent(TimelineAudioEvent event) {
    if (_disposed || _loadingTrack) return;
    switch (event.type) {
      case TimelineAudioEventType.playing:
        if (_playingFlag &&
            (state.phase == TimelinePhase.buffering ||
                state.phase == TimelinePhase.reconnecting ||
                state.phase == TimelinePhase.loading)) {
          state = state.copyWith(
            phase: _source == TimelineSource.fallback
                ? TimelinePhase.fallback
                : TimelinePhase.playing,
            statusMessage: null,
          );
        }
      case TimelineAudioEventType.paused:
        if (_playingFlag && !_pausedByUser) {
          // External pause (headphone unplug, audio focus loss): freeze cursor.
          _playingFlag = false;
          _boundaryTimer?.cancel();
          _boundaryTimer = null;
          _anchorPositionSec = _currentPositionSec();
          _anchorMonoMs = _monoNow();
          state = state.copyWith(
            phase: TimelinePhase.paused,
            positionSec: _anchorPositionSec,
          );
        }
      case TimelineAudioEventType.completed:
        if (_playingFlag &&
            !_boundaryInFlight &&
            state.phase != TimelinePhase.error) {
          _handleBoundary(fromCompletion: true);
        }
      case TimelineAudioEventType.stopped:
        // Explicit stop or release; ignored. Errors/stalls are handled via
        // the error event and the stall watchdog.
        break;
      case TimelineAudioEventType.error:
        _handlePlaybackIssue();
    }
  }

  // -------------------------------------------------------------------------
  // User controls (local only; never legacy room pause/resume endpoints)
  // -------------------------------------------------------------------------

  double _currentPositionSec() {
    if (!_playingFlag || _durationSec <= 0) {
      return state.positionSec
          .clamp(0.0, _durationSec <= 0 ? 0.0 : _durationSec)
          .toDouble();
    }
    return advancePositionSec(
      startPositionSec: _anchorPositionSec,
      elapsedMonoMs: _monoNow() - _anchorMonoMs,
      durationSec: _durationSec,
    );
  }

  Future<void> togglePlayPause() async {
    if (state.isPlaying) {
      await pause();
    } else if (state.phase == TimelinePhase.paused) {
      await resume();
    } else if (state.phase == TimelinePhase.error) {
      await retry();
    }
  }

  Future<void> pause() async {
    final bool active = state.isPlaying || (state.isBusy && state.hasTrack);
    if (!active || _port == null) return;
    _pausedByUser = true;
    final double position = _currentPositionSec();
    _anchorPositionSec = position;
    _anchorMonoMs = _monoNow();
    _playingFlag = false;
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    state = state.copyWith(phase: TimelinePhase.paused, positionSec: position);
    try {
      await _port!.pause();
    } catch (_) {
      // Local UI state remains paused; a later resume retries playback.
    }
  }

  Future<void> resume() async {
    if (state.phase != TimelinePhase.paused || _port == null) return;
    _pausedByUser = false;
    _sleepHoldPaused = false;
    if (_sleepDeadlineMonoMs == null) _sleepFadeFactor = 1.0;

    // Strict live: every play/resume fetches a fresh now snapshot and rejoins
    // the station's current live point. Never continue from the frozen offset.
    if (_source == TimelineSource.live && _api != null) {
      state = state.copyWith(
        phase: TimelinePhase.buffering,
        statusMessage: null,
        errorMessage: null,
      );
      try {
        final StationNow now = await _fetchTimedNow();
        if (_disposed || _pauseLatched) return;
        await _startLiveSegment(
          now,
          offsetSec: _liveOffsetFor(now, _monoNow()),
        );
        return;
      } on LaunchApiException catch (error) {
        if (_disposed || _pauseLatched) return;
        if (_isServerGateError(error)) {
          await _handleServerGateError(error);
          return;
        }
      } catch (_) {
        if (_disposed || _pauseLatched) return;
      }
      if (_disposed || _pauseLatched) return;
      _playingFlag = false;
      state = state.copyWith(
        phase: TimelinePhase.error,
        statusMessage: null,
        errorMessage:
            "Couldn't rejoin the live station. Check your connection and try again.",
      );
      return;
    }

    // Fallback playlist: rejoin its clock timeline at the current point too.
    if (_source == TimelineSource.fallback) {
      state = state.copyWith(
        phase: TimelinePhase.buffering,
        statusMessage: null,
        errorMessage: null,
      );
      try {
        await _startFallbackFromClock();
        if (!_disposed &&
            !_pauseLatched &&
            state.phase == TimelinePhase.buffering) {
          _enterPlaybackError(
            "Couldn't rejoin the backup playlist. Check your connection and try again.",
          );
        }
      } catch (_) {
        if (_disposed || _pauseLatched) return;
        _enterPlaybackError(
          "Couldn't rejoin the backup playlist. Check your connection and try again.",
        );
      }
      return;
    }

    _playingFlag = false;
    state = state.copyWith(
      phase: TimelinePhase.error,
      statusMessage: null,
      errorMessage:
          "Couldn't rejoin the live station. Check your connection and try again.",
    );
  }

  Future<void> toggleMute() async {
    _muted = !_muted;
    state = state.copyWith(isMuted: _muted, volume: _volume);
    try {
      await _port?.setVolume(_effectiveVolume());
    } catch (_) {
      // Volume change is best-effort; state reflects user intent.
    }
  }

  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0).toDouble();
    if (_volume > 0) _muted = false;
    state = state.copyWith(isMuted: _muted, volume: _volume);
    try {
      await _port?.setVolume(_effectiveVolume());
    } catch (_) {
      // Best-effort.
    }
  }

  /// Called when the app leaves the foreground (background / lock screen).
  ///
  /// iOS can stop delivering player position ticks while AVPlayer keeps
  /// playing in the background. Suspending the position-silence watchdog here
  /// prevents a false reconnect every [stallTimeout]; real player errors,
  /// completion events and the boundary timer remain active.
  void onAppBackgrounded() {
    if (_disposed) return;
    _appForeground = false;
    _lastPortMoveMonoMs = _monoNow();
  }

  /// Called when the app returns to the foreground. Rechecks the timeline.
  Future<void> onAppResumed() async {
    if (_disposed) return;
    _appForeground = true;
    _lastPortMoveMonoMs = _monoNow();
    if (!_started || _api == null) return;
    // A listener pause (or a sleep-timer pause) must survive an app resume:
    // only an explicit play gesture fetches a fresh now and rejoins live.
    if (_pauseLatched) return;
    if (state.phase == TimelinePhase.error) {
      await retry();
      return;
    }
    if (_source == TimelineSource.fallback) {
      await _attemptLiveRecovery();
      return;
    }
    if (state.phase == TimelinePhase.playing) {
      await _pollNow();
    }
  }

  /// Called when a dynamic maintenance / update gate clears. Resumes (
  /// retries) the radio automatically without any tap from the listener.
  Future<void> onGateCleared() async {
    if (_disposed) return;
    if (_sleepHoldPaused) return;
    if (!_started) {
      await start();
      return;
    }
    if (state.phase == TimelinePhase.idle) {
      await start();
      return;
    }
    if (state.phase == TimelinePhase.error) {
      await retry();
      return;
    }
    if (_source == TimelineSource.fallback) {
      await _attemptLiveRecovery();
      return;
    }
    await _pollNow();
  }
}
