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

@immutable
class _QueuedSegment {
  const _QueuedSegment({
    required this.id,
    required this.title,
    required this.caption,
    required this.durationSec,
    required this.isAiGenerated,
    required this.audioPath,
    required this.url,
    required this.scheduleVersion,
    this.startedAtMs,
    this.endsAtMs,
    this.fallbackTrackIndex,
  });

  final String id;
  final String title;
  final String caption;
  final double durationSec;
  final bool isAiGenerated;
  final String audioPath;
  final String url;
  final int scheduleVersion;
  final int? startedAtMs;
  final int? endsAtMs;
  final int? fallbackTrackIndex;
}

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
  static const int _upcomingQueueDepth = 2;
  static const int _queueReplaceSafetyWindowMs = 2500;
  static const int _queuedBoundarySlackMs = 2500;
  static const Duration _queuedAdvanceRetryDelay = Duration(milliseconds: 1500);
  static const int _queuedAdvanceMaxRetries = 2;

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;
  StreamSubscription<TimelineAudioEvent>? _eventSub;
  StreamSubscription<int?>? _indexSub;

  LaunchBootstrap? _bootstrap;
  LaunchApi? _api;
  TimelineAudioPort? _port;
  FallbackManifest? _fallbackManifestMemory;

  ServerClock _clock = const ServerClock.unsynced();
  int? _serverOffsetMs;

  bool _disposed = false;
  bool _started = false;
  bool _bound = false;

  /// Monotonic ownership token for asynchronous playback work. Every explicit
  /// transition (start/retry/pause/resume/gate/sleep expiry/source switch)
  /// invalidates older continuations so they cannot mutate state or the port.
  int _epoch = 0;
  int _operationSequence = 0;
  int? _activeFetchToken;

  String? _currentTrackId;
  int _scheduleVersion = 0;
  StationNow? _pendingNow;
  double _durationSec = 0;
  double? _nativeDurationSec;
  TimelineSource _source = TimelineSource.live;
  final List<_QueuedSegment> _queue = <_QueuedSegment>[];
  int _queueIndex = 0;
  int _queuedWatchdogRetries = 0;
  bool _queuedAdvanceInFlight = false;

  bool get _hasQueuedNext => _queueIndex + 1 < _queue.length;

  // Local playback anchor: position = anchorPosition + elapsed monotonic time.
  double _anchorPositionSec = 0;
  int _anchorMonoMs = 0;
  bool _playingFlag = false;
  bool _pausedByUser = false;

  int? _loadingOwner;
  int? _boundaryOwner;
  int? _pollOwner;
  int? _recoveringLiveOwner;
  int? _recoveringFallbackOwner;

  bool get _loadingTrack => _loadingOwner != null;
  bool get _boundaryInFlight => _boundaryOwner != null;
  bool get _pollInFlight => _pollOwner != null;
  bool get _recoveringLive => _recoveringLiveOwner != null;
  bool get _recoveringFallback => _recoveringFallbackOwner != null;

  int _pollFailures = 0;
  int _stalePollRetries = 0;
  bool _pollAgainAfterCurrent = false;
  bool _sawPortPosition = false;
  double? _lastProgressPositionSec;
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
    ref.listen<AsyncValue<BootstrapResolution>>(
      launchBootstrapControllerProvider,
      _onBootstrapUpdated,
    );
    ref.onDispose(_cleanup);
    return TimelineState.initial();
  }

  void _onBootstrapUpdated(
    AsyncValue<BootstrapResolution>? previous,
    AsyncValue<BootstrapResolution> next,
  ) {
    if (_disposed) return;
    final LaunchBootstrap? updated = next.value?.bootstrap;
    if (updated == null) return;
    final LaunchBootstrap? current = _bootstrap;
    if (current == null) return;
    if (current.hasSameOriginsAs(updated)) {
      _bootstrap = updated;
      return;
    }
    final bool apiChanged = current.apiOrigin != updated.apiOrigin;
    final bool cdnChanged = current.cdnOrigin != updated.cdnOrigin;
    if (current.fallbackPlaylistUrl != updated.fallbackPlaylistUrl) {
      _fallbackManifestMemory = null;
    }
    _bootstrap = updated;
    if (apiChanged) {
      unawaited(
        _syncApiAfterBootstrapChange(
          reconnect: _started && !_pauseLatched,
        ),
      );
      return;
    }
    if (_started && !_pauseLatched && cdnChanged) {
      unawaited(retry());
    }
  }

  Future<void> _syncApiAfterBootstrapChange({required bool reconnect}) async {
    try {
      final LaunchApi api = await ref.read(launchApiProvider.future);
      if (_disposed) return;
      _api = api;
      if (reconnect && !_pauseLatched) {
        await retry();
      }
    } catch (_) {
      // Next poll/retry will pick up the updated API when available.
    }
  }

  // -------------------------------------------------------------------------
  // Lifecycle
  // -------------------------------------------------------------------------

  int _monoNow() => _monoClock();
  int _wallNow() => DateTime.now().millisecondsSinceEpoch;
  int _serverNowMs() =>
      _clock.serverNowMs(monotonicNowMs: _monoNow(), wallNowMs: _wallNow());
  double _effectiveVolume() => (_muted ? 0.0 : _volume) * _sleepFadeFactor;

  bool _isCurrentEpoch(int epoch) => !_disposed && epoch == _epoch;

  bool _canContinue(int epoch) => _isCurrentEpoch(epoch) && !_pauseLatched;

  bool _isCurrentFetch(int epoch, int token) =>
      _canContinue(epoch) && _activeFetchToken == token;

  bool _isCurrentLoad(int epoch, int token) =>
      _canContinue(epoch) && _loadingOwner == token;

  /// Starts a new ownership epoch and releases all bookkeeping owned by older
  /// asynchronous work. Old continuations still finish their awaited calls,
  /// but their epoch no longer matches and they cannot mutate controller state
  /// or clear an owner installed by newer work.
  int _invalidateAsyncWork() {
    _epoch++;
    _activeFetchToken = null;
    _loadingOwner = null;
    _boundaryOwner = null;
    _pollOwner = null;
    _pollAgainAfterCurrent = false;
    _recoveringLiveOwner = null;
    _recoveringFallbackOwner = null;
    _pollRetryTimer?.cancel();
    _pollRetryTimer = null;
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    return _epoch;
  }

  /// True while playback is intentionally held paused (manual Pause, external
  /// audio pause, or sleep expiry). Async work started before that pause must
  /// re-check this after every await and must not load/start audio or replace
  /// the paused state.
  bool get _pauseLatched =>
      _pausedByUser || _sleepHoldPaused || state.phase == TimelinePhase.paused;

  void _cleanup() {
    _disposed = true;
    _started = false;
    _epoch++;
    _activeFetchToken = null;
    _loadingOwner = null;
    _boundaryOwner = null;
    _pollOwner = null;
    _recoveringLiveOwner = null;
    _recoveringFallbackOwner = null;
    _ticker?.cancel();
    _pollTimer?.cancel();
    _pollRetryTimer?.cancel();
    _boundaryTimer?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _eventSub?.cancel();
    _indexSub?.cancel();
    _ticker = null;
    _pollTimer = null;
    _pollRetryTimer = null;
    _boundaryTimer = null;
    _positionSub = null;
    _durationSub = null;
    _eventSub = null;
    _indexSub = null;
    _queue.clear();
    _queueIndex = 0;
    _queuedWatchdogRetries = 0;
    _queuedAdvanceInFlight = false;
    _pollAgainAfterCurrent = false;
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
    _durationSub = port.durationStream.listen((Duration duration) {
      // Timeline metadata remains authoritative for UI/progress, but the real
      // file duration may differ. Cache only the duration event for the
      // current track: reading a player getter at index-change time can still
      // expose the previous track's duration before the duration stream fires.
      final double seconds = duration.inMicroseconds / 1000000.0;
      if (!seconds.isFinite || seconds <= 0) return;
      _nativeDurationSec = seconds;
      if (_playingFlag && !_loadingTrack && _hasQueuedNext) {
        _scheduleBoundaryTimer();
      }
    });
    _eventSub = port.eventStream.listen(
      _onPortEvent,
      onError: (Object _) => _handlePlaybackIssue(),
    );
    _indexSub = port.currentIndexStream.listen(
      _onPortIndexChanged,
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
    final int epoch = _resetRuntimeForNewStart();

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
      if (!_canContinue(epoch)) return;
      _bootstrap = resolution.bootstrap;
      _api = api;
      _port ??= ref.read(timelineAudioPortProvider);
      _bindPort();
      await _connectLive(epoch);
    } catch (_) {
      if (!_canContinue(epoch)) return;
      await _enterFallback(
        'The live signal is unavailable.',
        expectedEpoch: epoch,
      );
    }
  }

  /// Retries after an error state without re-subscribing the audio port.
  Future<void> retry() async {
    if (_disposed) return;
    final BootstrapResolution? latest = ref
        .read(launchBootstrapControllerProvider)
        .value;
    if (latest != null && latest.bootstrap != _bootstrap) {
      if (_bootstrap?.fallbackPlaylistUrl !=
          latest.bootstrap.fallbackPlaylistUrl) {
        _fallbackManifestMemory = null;
      }
      _bootstrap = latest.bootstrap;
    }
    final LaunchApi? latestApi = ref.read(launchApiProvider).value;
    if (latestApi != null) {
      _api = latestApi;
    }
    if (!_started || _api == null || _bootstrap == null) {
      _started = false;
      await start();
      return;
    }
    final int epoch = _resetRuntimeForNewStart();
    state = TimelineState.initial().copyWith(
      phase: TimelinePhase.loading,
      source: TimelineSource.live,
      volume: _volume,
      isMuted: _muted,
      statusMessage: 'Tuning in to Midnight FM…',
    );
    await _connectLive(epoch);
  }

  int _resetRuntimeForNewStart() {
    final int epoch = _invalidateAsyncWork();
    _sleepHoldPaused = false;
    if (_sleepDeadlineMonoMs == null) _sleepFadeFactor = 1.0;
    _currentTrackId = null;
    _scheduleVersion = 0;
    _pendingNow = null;
    _source = TimelineSource.live;
    _durationSec = 0;
    _nativeDurationSec = null;
    _queue.clear();
    _queueIndex = 0;
    _queuedWatchdogRetries = 0;
    _queuedAdvanceInFlight = false;
    _anchorPositionSec = 0;
    _anchorMonoMs = _monoNow();
    _playingFlag = false;
    _pausedByUser = false;
    _pollFailures = 0;
    _stalePollRetries = 0;
    _pollAgainAfterCurrent = false;
    _sawPortPosition = false;
    _lastProgressPositionSec = null;
    _lastPortMoveMonoMs = _monoNow();
    _clock = const ServerClock.unsynced();
    _serverOffsetMs = null;
    return epoch;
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
    final int epoch = _invalidateAsyncWork();
    if (state.hasTrack && state.phase != TimelinePhase.error) {
      state = state.copyWith(
        phase: TimelinePhase.paused,
        positionSec: position,
        sleepRemainingSec: null,
      );
    } else if (state.sleepRemainingSec != null) {
      state = state.copyWith(sleepRemainingSec: null);
    }
    await _applyVolume();
    if (!_isCurrentEpoch(epoch)) return;
    try {
      await _port?.pause();
    } catch (_) {
      // The timer still ends locally even if the port is unavailable.
    }
  }

  // -------------------------------------------------------------------------
  // Live timeline
  // -------------------------------------------------------------------------

  Future<({StationNow now, int token})> _fetchTimedNow(int epoch) async {
    final int token = ++_operationSequence;
    _activeFetchToken = token;
    final int t0 = _monoNow();
    final StationNow now = await _api!.fetchNow();
    final int t1 = _monoNow();
    // Only the latest token within the owning epoch may commit a clock
    // sample. A poll that returns after a boundary fetch has taken over must
    // not overwrite the newer boundary clock.
    if (_isCurrentFetch(epoch, token)) _setClock(now, t0, t1);
    return (now: now, token: token);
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

  Future<void> _connectLive(int epoch) async {
    for (int attempt = 0; attempt < maxLiveConnectAttempts; attempt++) {
      try {
        final ({StationNow now, int token}) timed = await _fetchTimedNow(epoch);
        if (!_isCurrentFetch(epoch, timed.token)) return;
        final StationNow now = timed.now;
        _pollFailures = 0;
        await _startLiveSegment(
          now,
          offsetSec: _liveOffsetFor(now, _monoNow()),
          epoch: epoch,
        );
        return;
      } on LaunchApiException catch (error) {
        if (!_canContinue(epoch)) return;
        if (_isServerGateError(error)) {
          await _handleServerGateError(error);
          return;
        }
      } catch (_) {
        if (!_canContinue(epoch)) return;
      }
      if (attempt + 1 < maxLiveConnectAttempts) {
        if (!_canContinue(epoch)) return;
        state = state.copyWith(
          phase: TimelinePhase.reconnecting,
          reconnectAttempts: attempt + 1,
          statusMessage: 'Tuning in to the live signal…',
        );
        await Future<void>.delayed(const Duration(milliseconds: 350));
        if (!_canContinue(epoch)) return;
      }
    }
    if (!_canContinue(epoch)) return;
    await _enterFallback(
      'The live signal is unavailable.',
      expectedEpoch: epoch,
    );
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
    // Gate errors own the transition immediately. Any in-flight poll, load or
    // recovery from before the gate must not resurrect playback afterwards.
    _invalidateAsyncWork();
    _playingFlag = false;
    _pollFailures = 0;
    state = state.copyWith(
      phase: TimelinePhase.error,
      source: _source,
      statusMessage: null,
      errorMessage: _serverGateErrorMessage(error),
      serverRefreshSignal: state.serverRefreshSignal + 1,
    );
    await _pausePortQuietlyIfAvailable();
  }

  Future<void> _pausePortQuietlyIfAvailable() async {
    final TimelineAudioPort? port = _port;
    if (port == null) return;
    await _pausePortQuietly(port);
  }

  List<_QueuedSegment> _buildLiveUpcomingSegments(
    StationNow now,
    LaunchBootstrap bootstrap,
  ) {
    final List<NextTrack> playable = now.playableUpcomingTracks;
    final List<_QueuedSegment> segments = <_QueuedSegment>[];
    for (final NextTrack next in playable.take(_upcomingQueueDepth)) {
      segments.add(
        _QueuedSegment(
          id: next.id,
          title: next.title,
          caption: next.caption,
          durationSec: next.durationSec!,
          isAiGenerated: next.isAiGenerated,
          audioPath: next.audioPath!,
          url: bootstrap.cdnUrlFor(next.audioPath!).toString(),
          scheduleVersion: now.scheduleVersion,
          startedAtMs: next.startedAtMs,
          endsAtMs: next.endsAtMs,
        ),
      );
    }
    return segments;
  }

  String _queuedNextTitle({String fallback = ''}) {
    if (_queueIndex + 1 < _queue.length) {
      return _queue[_queueIndex + 1].title;
    }
    return fallback;
  }

  bool _upcomingQueueMatches(List<_QueuedSegment> desired) {
    final int existingCount = _queue.length - (_queueIndex + 1);
    if (existingCount != desired.length) return false;
    for (int i = 0; i < desired.length; i++) {
      final _QueuedSegment existing = _queue[_queueIndex + 1 + i];
      final _QueuedSegment target = desired[i];
      if (existing.id != target.id ||
          existing.url != target.url ||
          existing.scheduleVersion != target.scheduleVersion ||
          existing.startedAtMs != target.startedAtMs ||
          existing.endsAtMs != target.endsAtMs) {
        return false;
      }
    }
    return true;
  }

  Future<void> _syncLiveUpcomingQueue(StationNow now, {required int epoch}) async {
    final LaunchBootstrap? bootstrap = _bootstrap;
    final TimelineAudioPort? port = _port;
    if (bootstrap == null || port == null || !_canContinue(epoch)) return;
    if (_queue.isEmpty || _queueIndex >= _queue.length) return;
    final int baseIndex = _queueIndex;
    final int? nativeIndex = port.currentIndex;
    if (nativeIndex != null && nativeIndex != baseIndex) {
      // Index-stream delivery can lag the native queue. Reconcile first; the
      // snapshot in hand was built for the previous segment.
      _onPortIndexChanged(nativeIndex);
      return;
    }
    final List<_QueuedSegment> desired = _buildLiveUpcomingSegments(now, bootstrap);
    if (_upcomingQueueMatches(desired)) return;
    if (_playingFlag &&
        _durationSec > 0 &&
        _watchdogDurationSec() - _currentWatchdogPositionSec() <=
            _queueReplaceSafetyWindowMs / 1000.0) {
      // Do not mutate the tail while the current item is about to end. Let
      // AVQueuePlayer auto-advance first; the index-change poll then replaces
      // the tail against the new current item.
      return;
    }
    bool applied;
    try {
      applied = await port.replaceUpcoming(
        desired.map((_QueuedSegment s) => s.url).toList(growable: false),
        expectedCurrentIndex: baseIndex,
      );
    } catch (_) {
      // Queue tail sync is best-effort; boundary fallback remains active.
      return;
    }
    if (!applied) {
      // The native queue may have moved while the mutation was in flight even
      // though the mutation itself was applied before the index check failed.
      // Reconcile immediately if the native getter already points past base.
      final int? observedIndex = port.currentIndex;
      if (observedIndex != null && observedIndex != baseIndex) {
        _onPortIndexChanged(observedIndex);
      }
      return;
    }
    if (!_canContinue(epoch)) return;
    _commitUpcomingQueueReplacement(
      baseIndex,
      desired,
      source: TimelineSource.live,
      observedIndex: port.currentIndex,
    );
  }

  /// Applies a successful native tail replacement locally. If the native
  /// player auto-advanced during the final removal, its index now points into
  /// the newly appended tail: rebuild the local queue first and immediately
  /// re-apply that index from the rebuilt queue instead of treating the old
  /// local item at that numeric index as current.
  void _commitUpcomingQueueReplacement(
    int baseIndex,
    List<_QueuedSegment> desired, {
    required TimelineSource source,
    required int? observedIndex,
  }) {
    if (_source != source || baseIndex < 0 || baseIndex >= _queue.length) {
      return;
    }
    _queue
      ..removeRange(baseIndex + 1, _queue.length)
      ..addAll(desired);
    int? targetIndex = observedIndex;
    if (targetIndex == null || targetIndex <= baseIndex) {
      if (_queueIndex > baseIndex && _queueIndex < _queue.length) {
        targetIndex = _queueIndex;
      }
    }
    if (targetIndex != null &&
        targetIndex > baseIndex &&
        targetIndex < _queue.length) {
      _queueIndex = baseIndex;
      _onPortIndexChanged(targetIndex);
      return;
    }
    if (_queueIndex != baseIndex) return;
    if (_playingFlag && !_loadingTrack) {
      _scheduleBoundaryTimer();
    }
  }

  /// Loads [now]'s track and playable upcoming tracks into the native queue,
  /// seeks to [offsetSec] and plays.
  Future<void> _startLiveSegment(
    StationNow now, {
    required double offsetSec,
    required int epoch,
  }) async {
    if (!_canContinue(epoch)) return;
    final TimelineAudioPort port = _port!;
    final LaunchBootstrap bootstrap = _bootstrap!;
    final String url = bootstrap.cdnUrlFor(now.track.audioPath).toString();
    final double clamped = clampSeekSec(offsetSec, now.track.durationSec);
    final List<_QueuedSegment> queueSegments = <_QueuedSegment>[
      _QueuedSegment(
        id: now.track.id,
        title: now.track.title,
        caption: now.track.caption,
        durationSec: now.track.durationSec,
        isAiGenerated: now.track.isAiGenerated,
        audioPath: now.track.audioPath,
        url: url,
        scheduleVersion: now.scheduleVersion,
        startedAtMs: now.startedAtMs,
        endsAtMs: now.endsAtMs,
      ),
      ..._buildLiveUpcomingSegments(now, bootstrap),
    ];

    final int loadToken = ++_operationSequence;
    _loadingOwner = loadToken;
    _playingFlag = false;
    _currentTrackId = now.track.id;
    _scheduleVersion = now.scheduleVersion;
    _pendingNow = null;
    _source = TimelineSource.live;
    _durationSec = now.track.durationSec;
    _nativeDurationSec = null;
    _anchorPositionSec = clamped;
    _anchorMonoMs = _monoNow();
    _sawPortPosition = false;
    _lastProgressPositionSec = null;
    _lastPortMoveMonoMs = _monoNow();
    _queue
      ..clear()
      ..addAll(queueSegments);
    _queueIndex = 0;
    _queuedWatchdogRetries = 0;
    _queuedAdvanceInFlight = false;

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
      nextTitle: now.nextTrack?.title ?? _queuedNextTitle(),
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
      await port.loadQueue(
        queueSegments.map((_QueuedSegment s) => s.url).toList(growable: false),
        volume: _effectiveVolume(),
        initialPosition: clamped > 0
            ? Duration(milliseconds: (clamped * 1000).round())
            : null,
      );
      if (!_isCurrentLoad(epoch, loadToken)) return;
      _anchorPositionSec = clamped;
      _anchorMonoMs = _monoNow();
      if (!_isCurrentLoad(epoch, loadToken)) return;
      await port.play();
      if (!_isCurrentLoad(epoch, loadToken)) {
        // A play request that was already in flight can still start the
        // player after Pause/Sleep expiry invalidated this epoch. Stop that
        // late start only while the listener-facing state is still paused;
        // a newer resume owns the port and must not be interrupted.
        if (_pauseLatched) await _pausePortQuietly(port);
        return;
      }
      _playingFlag = true;
      _sawPortPosition = false;
      _lastProgressPositionSec = null;
      _lastPortMoveMonoMs = _monoNow();
      state = state.copyWith(
        phase: TimelinePhase.playing,
        positionSec: clamped,
        statusMessage: null,
      );
    } catch (error) {
      // A superseded load must not pause the newer source or report its own
      // cancellation as a playback failure.
      if (!_isCurrentEpoch(epoch) || _loadingOwner != loadToken) return;
      if (error is TimelineAudioCancelled) {
        // The port cancelled a pending load/seek/play because a system
        // interruption paused it while this controller epoch was still live.
        // That is an external pause, not silence success and not an error.
        _latchExternalPause();
        return;
      }
      await _pausePortQuietly(port);
      if (!_isCurrentEpoch(epoch) || _loadingOwner != loadToken) return;
      if (_pauseLatched) return;
      _enterPlaybackError(
        'Playback is unavailable right now. Check your connection and try again.',
      );
      rethrow;
    } finally {
      if (_loadingOwner == loadToken) _loadingOwner = null;
      if (_playingFlag && _isCurrentEpoch(epoch) && !_pauseLatched) {
        // _scheduleBoundaryTimer ignores calls while a load is owned, so arm
        // it once the loading owner is released after a successful start.
        _scheduleBoundaryTimer();
      }
    }
  }

  Future<void> _pollNow() async {
    if (_disposed ||
        _boundaryInFlight ||
        _recoveringLive ||
        _loadingTrack ||
        _api == null ||
        _source != TimelineSource.live ||
        _pauseLatched) {
      return;
    }
    if (_pollInFlight) {
      // A native index change during an in-flight poll asks for a fresh now
      // snapshot, but that poll's captured currentId becomes stale by the time
      // it returns. Remember the request and run it right after finally clears
      // _pollOwner instead of silently dropping it until the 15 s timer.
      _pollAgainAfterCurrent = true;
      return;
    }
    _pollAgainAfterCurrent = false;
    final String? currentId = _currentTrackId;
    if (currentId == null) return;
    final int epoch = _epoch;
    _pollOwner = epoch;
    try {
      final ({StationNow now, int token}) timed = await _fetchTimedNow(epoch);
      if (!_isCurrentFetch(epoch, timed.token) ||
          _source != TimelineSource.live ||
          _currentTrackId != currentId) {
        return;
      }
      final StationNow now = timed.now;
      _pollFailures = 0;
      final TimelineDecision decision = decideTimelineUpdate(
        currentTrackId: currentId,
        currentScheduleVersion: _scheduleVersion,
        localPositionSec: _currentPositionSec(),
        localDurationSec: _durationSec,
        incoming: now,
      );
      if (decision.switchesTrack) {
        if (_isEarlierQueuedTrack(now)) {
          // The native queue has already crossed the boundary while the server
          // snapshot was sampled just before it. Never jump back to the
          // finished item; retry shortly so short tracks still refill the tail.
          _pendingNow = null;
          if (_stalePollRetries < 3) {
            _stalePollRetries++;
            _scheduleStalePollRetry(epoch);
          }
          return;
        }
        _stalePollRetries = 0;
        // The station already crossed into a new segment: switch/seek to it.
        final double offset = _liveOffsetFor(now, _monoNow());
        await _startLiveSegment(now, offsetSec: offset, epoch: epoch);
      } else {
        _stalePollRetries = 0;
        // Mid-track: never restart audio; remember pending schedule version
        // and hot-swap upcoming items in the native queue when they change.
        _pendingNow = now;
        await _syncLiveUpcomingQueue(now, epoch: epoch);
        if (!_isCurrentFetch(epoch, timed.token) ||
            _source != TimelineSource.live ||
            _currentTrackId != currentId) {
          return;
        }
        state = state.copyWith(
          // Prefer what is actually queued/applied in the native playlist; a
          // failed or deferred tail hot-swap must not show a future title as
          // if it were the next audible segment.
          nextTitle: _queuedNextTitle(
            fallback: now.nextTrack?.title ?? state.nextTitle,
          ),
          pendingScheduleVersion: decision.pendingScheduleVersion,
          rttMs: _clock.rttMs,
          serverOffsetMs: _serverOffsetMs,
        );
      }
    } on LaunchApiException catch (error) {
      if (!_canContinue(epoch) || _source != TimelineSource.live) {
        return;
      }
      if (_isServerGateError(error)) {
        await _handleServerGateError(error);
        return;
      }
      _pollFailures++;
      if (_pollFailures >= maxPollFailures) {
        await _enterFallback(
          'The live timeline is unreachable.',
          expectedEpoch: epoch,
        );
      } else {
        _schedulePollRetry(epoch);
      }
    } catch (_) {
      if (!_canContinue(epoch) || _source != TimelineSource.live) {
        return;
      }
      _pollFailures++;
      if (_pollFailures >= maxPollFailures) {
        await _enterFallback(
          'The live timeline is unreachable.',
          expectedEpoch: epoch,
        );
      } else {
        _schedulePollRetry(epoch);
      }
    } finally {
      final bool ownedPoll = _pollOwner == epoch;
      if (ownedPoll) _pollOwner = null;
      // Only the poll that still owns _pollOwner may consume the follow-up
      // flag; a new epoch may already have set its own flag while this old
      // request was unwinding.
      if (ownedPoll && _pollAgainAfterCurrent) {
        _pollAgainAfterCurrent = false;
        // Gate/pause/boundary handlers may have invalidated this epoch while
        // the poll was in flight; never let a queued follow-up bypass them.
        if (_isCurrentEpoch(epoch) &&
            _source == TimelineSource.live &&
            state.phase != TimelinePhase.error &&
            !_pauseLatched &&
            _api != null) {
          unawaited(_pollNow());
        }
      }
    }
  }

  void _schedulePollRetry(int epoch) {
    _pollRetryTimer?.cancel();
    _pollRetryTimer = Timer(const Duration(milliseconds: 900), () {
      if (!_isCurrentEpoch(epoch)) return;
      if (_source == TimelineSource.live &&
          _pollFailures > 0 &&
          _pollFailures < maxPollFailures &&
          state.phase != TimelinePhase.error) {
        _pollNow();
      }
    });
  }

  void _scheduleStalePollRetry(int epoch) {
    _pollRetryTimer?.cancel();
    _pollRetryTimer = Timer(const Duration(milliseconds: 1600), () {
      if (!_isCurrentEpoch(epoch) || _pauseLatched) return;
      if (_source != TimelineSource.live || state.phase == TimelinePhase.error) {
        return;
      }
      if (_pollInFlight ||
          _boundaryInFlight ||
          _recoveringLive ||
          _loadingTrack) {
        return;
      }
      _pollNow();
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
    if (!_hasQueuedNext &&
        _durationSec > 0 &&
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

  double _watchdogDurationSec() {
    final double? nativeDuration = _nativeDurationSec;
    if (nativeDuration != null &&
        nativeDuration.isFinite &&
        nativeDuration > 0) {
      // Trust the current track's real duration in both directions: a shorter
      // file must not wait until metadata end before the queue can be nudged.
      return nativeDuration;
    }
    return _durationSec;
  }

  double _currentWatchdogPositionSec() {
    final double duration = _watchdogDurationSec();
    if (!_playingFlag || duration <= 0) {
      return state.positionSec
          .clamp(0.0, duration <= 0 ? 0.0 : duration)
          .toDouble();
    }
    return advancePositionSec(
      startPositionSec: _anchorPositionSec,
      elapsedMonoMs: _monoNow() - _anchorMonoMs,
      durationSec: duration,
    );
  }

  /// Schedules a one-shot boundary wake-up. When the next track is already
  /// pre-queued in the native player, normal transitions still run first via
  /// the native index stream / completed event. The slack timer is only a
  /// safety net for iOS lock-screen runs where AVQueuePlayer can reach the end
  /// of the current item without auto-advancing; the watchdog then nudges the
  /// same native queue to its next item instead of stopping the audio.
  void _scheduleBoundaryTimer() {
    if (_disposed || !_playingFlag || _loadingTrack || _durationSec <= 0) {
      _boundaryTimer?.cancel();
      _boundaryTimer = null;
      _queuedWatchdogRetries = 0;
      return;
    }
    final int epoch = _epoch;
    final bool hasQueuedNext = _hasQueuedNext;
    final int marginMs = hasQueuedNext ? _queuedBoundarySlackMs : 60;
    final double remaining =
        _watchdogDurationSec() - _currentWatchdogPositionSec();
    if (remaining <= 0) {
      // Position callbacks can keep arriving after metadata duration (actual
      // file slightly longer, raw position clamped to _durationSec). Never
      // cancel the already-armed timer in that case; canceling here used to
      // remove the only recovery path for the current boundary.
      final Timer? pending = _boundaryTimer;
      if (pending != null && pending.isActive) return;
      if (_queuedAdvanceInFlight) return;
      _queuedWatchdogRetries = 0;
      _armBoundaryTimer(Duration(milliseconds: marginMs), epoch, hasQueuedNext);
      return;
    }
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    _queuedWatchdogRetries = 0;
    _armBoundaryTimer(
      Duration(milliseconds: (remaining * 1000).round() + marginMs),
      epoch,
      hasQueuedNext,
    );
  }

  void _armBoundaryTimer(Duration delay, int epoch, bool hasQueuedNext) {
    _boundaryTimer?.cancel();
    _boundaryTimer = Timer(delay, () {
      if (!_canContinue(epoch) || !_playingFlag || _loadingTrack) return;
      if (hasQueuedNext) {
        _onQueuedBoundaryWatchdog(expectedEpoch: epoch);
      } else {
        _handleBoundary(fromCompletion: true, expectedEpoch: epoch);
      }
    });
  }

  /// A queued next item is owned by the native player. If the index stream
  /// event is merely late, reconcile it from the native getter. If the native
  /// queue really failed to auto-advance (observed while an iPhone is locked),
  /// nudge that same native queue to its next item without stop/reload.
  void _onQueuedBoundaryWatchdog({required int expectedEpoch}) {
    if (!_canContinue(expectedEpoch) || !_playingFlag || _loadingTrack) return;
    final int? nativeIndex = _port?.currentIndex;
    if (nativeIndex != null && nativeIndex > _queueIndex) {
      if (nativeIndex < _queue.length) {
        // The index stream can be delayed while backgrounded; reconcile from
        // the native getter and let the normal index handler refill the tail.
        _onPortIndexChanged(nativeIndex);
        return;
      }
    }
    if (!_hasQueuedNext) {
      _handleBoundary(fromCompletion: true, expectedEpoch: expectedEpoch);
      return;
    }
    if (_queuedAdvanceInFlight) return;
    _queuedAdvanceInFlight = true;
    unawaited(_forceQueuedAdvance(expectedEpoch));
  }

  Future<void> _forceQueuedAdvance(int expectedEpoch) async {
    final int expectedIndex = _queueIndex;
    try {
      if (_canContinue(expectedEpoch) &&
          _playingFlag &&
          !_loadingTrack &&
          _hasQueuedNext) {
        await _port?.advanceToNextQueueItem();
      }
    } catch (_) {
      // The retry / full boundary path below still applies.
    }
    if (_isCurrentEpoch(expectedEpoch)) {
      _queuedAdvanceInFlight = false;
    }
    if (!_canContinue(expectedEpoch) || !_playingFlag || _loadingTrack) {
      return;
    }
    final int? index = _port?.currentIndex;
    if (index != null && index > expectedIndex && index < _queue.length) {
      _onPortIndexChanged(index);
      return;
    }
    if (!_hasQueuedNext) return;
    _queuedWatchdogRetries++;
    if (_queuedWatchdogRetries <= _queuedAdvanceMaxRetries) {
      _boundaryTimer?.cancel();
      _boundaryTimer = Timer(_queuedAdvanceRetryDelay, () {
        _onQueuedBoundaryWatchdog(expectedEpoch: expectedEpoch);
      });
      return;
    }
    _queuedWatchdogRetries = 0;
    unawaited(
      _handleBoundary(fromCompletion: true, expectedEpoch: expectedEpoch),
    );
  }

  bool _isEarlierQueuedTrack(StationNow now) {
    if (_queueIndex <= 0 || _queueIndex >= _queue.length) return false;
    final _QueuedSegment active = _queue[_queueIndex];
    final int? activeStartedAtMs = active.startedAtMs;
    if (activeStartedAtMs != null) {
      // Compare schedule time, not just id: a popular/cyclic track can be
      // scheduled again hours later and must still sync normally.
      return now.startedAtMs < activeStartedAtMs;
    }
    // Timestamp-less fallback: only the immediately previous item (not the
    // whole played history) can be the pre-boundary snapshot we ignore.
    return _queue[_queueIndex - 1].id == now.track.id &&
        now.track.id != active.id;
  }

  Future<void> _handleBoundary({
    required bool fromCompletion,
    bool fromNativeCompletion = false,
    int? expectedEpoch,
  }) async {
    final int requestedEpoch = expectedEpoch ?? _epoch;
    if (!_canContinue(requestedEpoch) ||
        _boundaryInFlight ||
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
    if (fromNativeCompletion) {
      // Trust the real native player completion event unconditionally even if
      // the audio file is shorter than metadata or background clock drifted.
    } else if (fromCompletion) {
      if (_durationSec > 0 && position < _durationSec - 2.0) return;
    } else if (!isAtTrackBoundary(position, _durationSec, toleranceSec: 0.2)) {
      return;
    }

    // Taking over at a boundary invalidates any in-flight poll from the old
    // segment before it can commit a clock sample or apply its snapshot. The
    // boundary gets a fresh epoch so poll and boundary work never share an
    // ownership token.
    final int epoch = _invalidateAsyncWork();
    _boundaryOwner = epoch;
    final String? finishedTrackId = _currentTrackId;
    try {
      if (_source == TimelineSource.fallback) {
        _playingFlag = false;
        await _advanceFallback(epoch);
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
          epoch: epoch,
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
          final ({StationNow now, int token}) timed = await _fetchTimedNow(
            epoch,
          );
          if (!_isCurrentFetch(epoch, timed.token)) return;
          final StationNow now = timed.now;
          if (now.track.id != finishedTrackId) {
            await _startLiveSegment(
              now,
              offsetSec: _liveOffsetFor(now, _monoNow()),
              epoch: epoch,
            );
            return;
          }
        } catch (_) {
          if (!_canContinue(epoch)) return;
          break;
        }
        if (attempt < 2) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
          if (!_canContinue(epoch)) return;
        }
      }
      if (!_canContinue(epoch)) return;
      await _enterFallback(
        'Could not load the next track from the live signal.',
        expectedEpoch: epoch,
      );
    } catch (_) {
      if (!_canContinue(epoch)) return;
      await _recoverLivePlayback();
    } finally {
      if (_boundaryOwner == epoch) _boundaryOwner = null;
    }
  }

  // -------------------------------------------------------------------------
  // Fallback playlist
  // -------------------------------------------------------------------------

  Future<void> _enterFallback(String reason, {int? expectedEpoch}) async {
    if (_disposed || _pauseLatched) return;
    if (expectedEpoch != null && !_isCurrentEpoch(expectedEpoch)) return;
    final int epoch = _invalidateAsyncWork();
    _source = TimelineSource.fallback;
    _pendingNow = null;
    _playingFlag = false;
    // Live API became unreachable: silently revalidate bootstrap.json so a
    // migrated api_origin / cdn_origin is discovered without restarting the app.
    unawaited(
      ref
          .read(launchBootstrapControllerProvider.notifier)
          .refreshSilently(force: true),
    );
    state = state.copyWith(
      phase: TimelinePhase.loading,
      source: TimelineSource.fallback,
      statusMessage: 'Live signal unavailable — playing the backup playlist…',
      errorMessage: null,
      isFallbackFromLive: true,
      pendingScheduleVersion: null,
    );
    final FallbackManifest? manifest = await _loadFallbackManifest();
    if (!_canContinue(epoch)) return;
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
      await _startFallbackFromClock(reason: reason, epoch: epoch);
    } catch (_) {
      if (!_canContinue(epoch)) return;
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

  Future<void> _startFallbackFromClock({
    String? reason,
    required int epoch,
  }) async {
    if (!_canContinue(epoch)) return;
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
      if (!_canContinue(epoch)) return;
      cursor = manifest.cursorAt(_serverNowMs());
      if (cursor == null) return;
    }
    await _playFallbackCursor(manifest, cursor, reason: reason, epoch: epoch);
  }

  List<_QueuedSegment> _buildFallbackUpcomingSegments(
    FallbackManifest manifest,
    int currentTrackIndex,
    LaunchBootstrap bootstrap,
  ) {
    if (manifest.gapMs > 0 || manifest.tracks.isEmpty) {
      return const <_QueuedSegment>[];
    }
    final List<_QueuedSegment> segments = <_QueuedSegment>[];
    for (int step = 1; step <= _upcomingQueueDepth; step++) {
      final int nextIndex = (currentTrackIndex + step) % manifest.tracks.length;
      final FallbackTrack track = manifest.tracks[nextIndex];
      segments.add(
        _QueuedSegment(
          id: track.id,
          title: track.title,
          caption: track.caption,
          durationSec: track.durationSec,
          isAiGenerated: track.isAiGenerated,
          audioPath: track.audioPath,
          url: bootstrap.cdnUrlFor(track.audioPath).toString(),
          scheduleVersion: manifest.scheduleVersion,
          fallbackTrackIndex: nextIndex,
        ),
      );
    }
    return segments;
  }

  Future<void> _syncFallbackUpcomingQueue(int currentTrackIndex, int epoch) async {
    final FallbackManifest? manifest = _fallbackManifestMemory;
    final LaunchBootstrap? bootstrap = _bootstrap;
    final TimelineAudioPort? port = _port;
    if (manifest == null ||
        bootstrap == null ||
        port == null ||
        !_canContinue(epoch) ||
        _source != TimelineSource.fallback) {
      return;
    }
    if (_queue.isEmpty || _queueIndex >= _queue.length) return;
    final int baseIndex = _queueIndex;
    final int? nativeIndex = port.currentIndex;
    if (nativeIndex != null && nativeIndex != baseIndex) {
      _onPortIndexChanged(nativeIndex);
      return;
    }
    final List<_QueuedSegment> desired = _buildFallbackUpcomingSegments(
      manifest,
      currentTrackIndex,
      bootstrap,
    );
    if (_upcomingQueueMatches(desired)) return;
    bool applied;
    try {
      applied = await port.replaceUpcoming(
        desired.map((_QueuedSegment s) => s.url).toList(growable: false),
        expectedCurrentIndex: baseIndex,
      );
    } catch (_) {
      // Best-effort tail refill.
      return;
    }
    if (!applied) {
      final int? observedIndex = port.currentIndex;
      if (observedIndex != null && observedIndex != baseIndex) {
        _onPortIndexChanged(observedIndex);
      }
      return;
    }
    if (!_canContinue(epoch)) return;
    _commitUpcomingQueueReplacement(
      baseIndex,
      desired,
      source: TimelineSource.fallback,
      observedIndex: port.currentIndex,
    );
  }

  Future<void> _playFallbackCursor(
    FallbackManifest manifest,
    FallbackCursor cursor, {
    String? reason,
    required int epoch,
  }) async {
    if (!_canContinue(epoch)) return;
    final TimelineAudioPort port = _port!;
    final LaunchBootstrap bootstrap = _bootstrap!;
    final String url = bootstrap.cdnUrlFor(cursor.track.audioPath).toString();
    final double offset = clampSeekSec(
      cursor.offsetSec,
      cursor.track.durationSec,
    );
    final List<_QueuedSegment> queueSegments = <_QueuedSegment>[
      _QueuedSegment(
        id: cursor.track.id,
        title: cursor.track.title,
        caption: cursor.track.caption,
        durationSec: cursor.track.durationSec,
        isAiGenerated: cursor.track.isAiGenerated,
        audioPath: cursor.track.audioPath,
        url: url,
        scheduleVersion: manifest.scheduleVersion,
        fallbackTrackIndex: cursor.trackIndex,
      ),
      ..._buildFallbackUpcomingSegments(manifest, cursor.trackIndex, bootstrap),
    ];

    final int loadToken = ++_operationSequence;
    _loadingOwner = loadToken;
    _playingFlag = false;
    _source = TimelineSource.fallback;
    _currentTrackId = cursor.track.id;
    _scheduleVersion = manifest.scheduleVersion;
    _pendingNow = null;
    _durationSec = cursor.track.durationSec;
    _nativeDurationSec = null;
    _anchorPositionSec = offset;
    _anchorMonoMs = _monoNow();
    _sawPortPosition = false;
    _lastProgressPositionSec = null;
    _lastPortMoveMonoMs = _monoNow();
    _queue
      ..clear()
      ..addAll(queueSegments);
    _queueIndex = 0;
    _queuedWatchdogRetries = 0;
    _queuedAdvanceInFlight = false;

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
      await port.loadQueue(
        queueSegments.map((_QueuedSegment s) => s.url).toList(growable: false),
        volume: _effectiveVolume(),
        initialPosition: offset > 0
            ? Duration(milliseconds: (offset * 1000).round())
            : null,
      );
      if (!_isCurrentLoad(epoch, loadToken) ||
          _source != TimelineSource.fallback) {
        return;
      }
      _anchorPositionSec = offset;
      _anchorMonoMs = _monoNow();
      if (!_isCurrentLoad(epoch, loadToken)) return;
      await port.play();
      if (!_isCurrentLoad(epoch, loadToken) ||
          _source != TimelineSource.fallback) {
        if (_pauseLatched) await _pausePortQuietly(port);
        return;
      }
      _playingFlag = true;
      _sawPortPosition = false;
      _lastProgressPositionSec = null;
      _lastPortMoveMonoMs = _monoNow();
      state = state.copyWith(
        phase: TimelinePhase.fallback,
        positionSec: offset,
        statusMessage: 'Live signal unavailable — playing the backup playlist.',
      );
    } catch (error) {
      if (!_isCurrentEpoch(epoch) || _loadingOwner != loadToken) return;
      if (error is TimelineAudioCancelled) {
        _latchExternalPause();
        return;
      }
      await _pausePortQuietly(port);
      if (!_isCurrentEpoch(epoch) || _loadingOwner != loadToken) return;
      if (_pauseLatched) return;
      _enterPlaybackError(
        'Playback is unavailable right now. Check your connection and try again.',
      );
      rethrow;
    } finally {
      if (_loadingOwner == loadToken) _loadingOwner = null;
      if (_playingFlag && _isCurrentEpoch(epoch) && !_pauseLatched) {
        _scheduleBoundaryTimer();
      }
    }
  }

  Future<void> _advanceFallback(int epoch) async {
    if (!_canContinue(epoch)) return;
    final FallbackManifest? manifest = _fallbackManifestMemory;
    if (manifest == null) {
      await _enterFallback(
        'Refreshing the backup playlist.',
        expectedEpoch: epoch,
      );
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
      if (!_canContinue(epoch)) return;
      cursor = manifest.cursorAt(_serverNowMs());
      if (cursor == null) return;
    }
    await _playFallbackCursor(manifest, cursor, epoch: epoch);
  }

  Future<void> _attemptLiveRecovery() async {
    if (_disposed ||
        _pauseLatched ||
        _recoveringLive ||
        _recoveringFallback ||
        _api == null ||
        _loadingTrack) {
      return;
    }
    final int watchEpoch = _epoch;
    int? ownedEpoch = watchEpoch;
    _recoveringLiveOwner = watchEpoch;
    try {
      ({StationNow now, int token})? timed;
      try {
        timed = await _fetchTimedNow(watchEpoch);
      } on LaunchApiException catch (error) {
        if (_canContinue(watchEpoch) && _isServerGateError(error)) {
          // Keep playing the backup playlist, but let the shell revalidate
          // flags so a maintenance gate or flag change can surface.
          state = state.copyWith(
            serverRefreshSignal: state.serverRefreshSignal + 1,
          );
        }
        return;
      } catch (_) {
        // Stay on the backup playlist until the next poll.
        return;
      }
      if (!_isCurrentFetch(watchEpoch, timed.token) ||
          _source != TimelineSource.fallback ||
          _loadingTrack ||
          _boundaryInFlight) {
        return;
      }
      final StationNow now = timed.now;

      // Claim the switch to live. If loading/starting live then fails, the
      // fallback source has already been replaced in the single player, so
      // explicitly rejoin the backup timeline from its clock instead of
      // leaving the listener in a broken reviewing/error state.
      final int liveEpoch = _invalidateAsyncWork();
      ownedEpoch = liveEpoch;
      _recoveringLiveOwner = liveEpoch;
      _pollFailures = 0;
      try {
        await _startLiveSegment(
          now,
          offsetSec: _liveOffsetFor(now, _monoNow()),
          epoch: liveEpoch,
        );
      } catch (_) {
        if (!_canContinue(liveEpoch)) return;
        await _enterFallback(
          'The live stream could not be recovered.',
          expectedEpoch: liveEpoch,
        );
      }
    } finally {
      if (_recoveringLiveOwner == ownedEpoch) _recoveringLiveOwner = null;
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
    final int epoch = _invalidateAsyncWork();
    _recoveringLiveOwner = epoch;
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
        if (!_canContinue(epoch)) return;
        if (attempt > 0) {
          state = state.copyWith(reconnectAttempts: attempt + 1);
          await Future<void>.delayed(const Duration(milliseconds: 500));
          if (!_canContinue(epoch)) return;
        }
        try {
          final ({StationNow now, int token}) timed = await _fetchTimedNow(
            epoch,
          );
          if (!_isCurrentFetch(epoch, timed.token)) return;
          final StationNow now = timed.now;
          _pollFailures = 0;
          await _startLiveSegment(
            now,
            offsetSec: _liveOffsetFor(now, _monoNow()),
            epoch: epoch,
          );
          return;
        } on LaunchApiException catch (error) {
          if (!_canContinue(epoch)) return;
          if (_isServerGateError(error)) {
            await _handleServerGateError(error);
            return;
          }
          // Try again, then fall back.
        } catch (_) {
          // Try again, then fall back.
        }
      }
      if (!_canContinue(epoch)) return;
      await _enterFallback(
        'The live stream could not be recovered.',
        expectedEpoch: epoch,
      );
    } finally {
      if (_recoveringLiveOwner == epoch) _recoveringLiveOwner = null;
    }
  }

  Future<void> _recoverFallbackPlayback() async {
    if (_disposed || _pauseLatched || _recoveringFallback) return;
    final int epoch = _invalidateAsyncWork();
    _recoveringFallbackOwner = epoch;
    _playingFlag = false;
    _lastPortMoveMonoMs = _monoNow();
    state = state.copyWith(
      phase: TimelinePhase.reconnecting,
      statusMessage: 'Backup stream interrupted — reloading…',
    );
    try {
      final FallbackManifest? manifest = await _loadFallbackManifest();
      if (!_canContinue(epoch)) return;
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
      await _startFallbackFromClock(epoch: epoch);
    } catch (_) {
      if (!_canContinue(epoch)) return;
      state = state.copyWith(
        phase: TimelinePhase.error,
        source: TimelineSource.fallback,
        statusMessage: null,
        errorMessage:
            'Playback is unavailable right now. Check your connection and try again.',
      );
    } finally {
      if (_recoveringFallbackOwner == epoch) _recoveringFallbackOwner = null;
    }
  }

  // -------------------------------------------------------------------------
  // Port callbacks
  // -------------------------------------------------------------------------

  void _onPortPosition(Duration position) {
    if (_disposed || !_playingFlag || _loadingTrack) return;
    if (_durationSec <= 0) return;
    final int mono = _monoNow();
    final double rawPosSec = position.inMilliseconds / 1000.0;
    final double watchdogDuration = _watchdogDurationSec();
    final double progressPosSec = rawPosSec
        .clamp(0.0, watchdogDuration <= 0 ? 0.0 : watchdogDuration)
        .toDouble();
    final double posSec = progressPosSec
        .clamp(0.0, _durationSec)
        .toDouble();
    // Event arrival is not progress. Only a monotonic advance refreshes the
    // stall clock and re-arms (never clears retries for) the queued boundary
    // watchdog. Repeated identical snapshots while a locked player is stalled
    // must not perpetually postpone the nudge.
    final bool firstPosition = !_sawPortPosition;
    final bool advanced = firstPosition ||
        _lastProgressPositionSec == null ||
        progressPosSec > _lastProgressPositionSec! + 0.01;
    if (firstPosition) _sawPortPosition = true;
    if (advanced) {
      _lastProgressPositionSec = progressPosSec;
      _lastPortMoveMonoMs = mono;
    }
    // Keep the raw (possibly beyond-metadata) reported position in the anchor
    // so UI/state follows the player; only `advanced` re-arms the watchdog.
    _anchorPositionSec = progressPosSec;
    _anchorMonoMs = mono;
    if ((state.positionSec - posSec).abs() >= 0.04 ||
        state.playerPositionSec != posSec) {
      state = state.copyWith(positionSec: posSec, playerPositionSec: posSec);
    }
    if (advanced && _hasQueuedNext && _playingFlag && !_loadingTrack) {
      // Re-anchor the boundary safety net to real player progress so a slow
      // load or timer jitter cannot make the nudge fire while audio remains.
      _scheduleBoundaryTimer();
    }
  }

  /// Pause immediately for a system-side pause (focus loss, route change,
  /// USB/BT disconnect, or a cancelled command from that interruption). This
  /// latches the state and invalidates every in-flight operation; only an
  /// explicit listener Play can leave it.
  void _latchExternalPause() {
    if (_disposed || _pauseLatched) return;
    final double position = _currentPositionSec();
    _playingFlag = false;
    _invalidateAsyncWork();
    _anchorPositionSec = position;
    _anchorMonoMs = _monoNow();
    state = state.copyWith(phase: TimelinePhase.paused, positionSec: position);
  }

  void _onPortIndexChanged(int? index) {
    if (_disposed || !_playingFlag || _loadingTrack || _pauseLatched) return;
    if (index == null || index <= _queueIndex || index >= _queue.length) return;
    _queueIndex = index;
    _queuedWatchdogRetries = 0;
    _queuedAdvanceInFlight = false;
    _stalePollRetries = 0;
    final _QueuedSegment active = _queue[index];
    final int mono = _monoNow();
    _currentTrackId = active.id;
    _durationSec = active.durationSec;
    _nativeDurationSec = null;
    _scheduleVersion = active.scheduleVersion;
    _pendingNow = null;
    _anchorPositionSec = 0;
    _anchorMonoMs = mono;
    _sawPortPosition = false;
    _lastProgressPositionSec = null;
    _lastPortMoveMonoMs = mono;

    state = state.copyWith(
      phase: _source == TimelineSource.fallback
          ? TimelinePhase.fallback
          : TimelinePhase.playing,
      trackId: active.id,
      title: active.title,
      caption: active.caption,
      isAiGenerated: active.isAiGenerated,
      durationSec: active.durationSec,
      positionSec: 0,
      playerPositionSec: null,
      nextTitle: _queuedNextTitle(),
      audioPath: active.audioPath,
      scheduleVersion: active.scheduleVersion,
      pendingScheduleVersion: null,
      statusMessage: _source == TimelineSource.fallback
          ? 'Live signal unavailable — playing the backup playlist.'
          : null,
    );
    _scheduleBoundaryTimer();

    if (_source == TimelineSource.live) {
      // Audio is actively playing in the native queue; immediately refresh
      // /v1/station/now to refill the tail while iOS keeps the process awake.
      unawaited(_pollNow());
    } else if (_source == TimelineSource.fallback &&
        active.fallbackTrackIndex != null) {
      unawaited(_syncFallbackUpcomingQueue(active.fallbackTrackIndex!, _epoch));
    }
  }

  void _onPortEvent(TimelineAudioEvent event) {
    if (_disposed) return;
    if (_loadingTrack) {
      // A system pause can arrive while load/seek/play is settling. It is not
      // an old-source event to discard: latch it so the pending load cannot
      // mark the timeline playing with no audible audio.
      if (event.type == TimelineAudioEventType.paused &&
          !_pausedByUser &&
          state.hasTrack) {
        _latchExternalPause();
      }
      return;
    }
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
          _latchExternalPause();
        }
      case TimelineAudioEventType.completed:
        if (_playingFlag &&
            !_boundaryInFlight &&
            state.phase != TimelinePhase.error) {
          _handleBoundary(fromCompletion: true, fromNativeCompletion: true);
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
    final double position = _currentPositionSec();
    _pausedByUser = true;
    _invalidateAsyncWork();
    _anchorPositionSec = position;
    _anchorMonoMs = _monoNow();
    _playingFlag = false;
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
    final int epoch = _invalidateAsyncWork();

    // Strict live: every play/resume fetches a fresh now snapshot and rejoins
    // the station's current live point. Never continue from the frozen offset.
    if (_source == TimelineSource.live && _api != null) {
      state = state.copyWith(
        phase: TimelinePhase.buffering,
        statusMessage: null,
        errorMessage: null,
      );
      try {
        final ({StationNow now, int token}) timed = await _fetchTimedNow(epoch);
        if (!_isCurrentFetch(epoch, timed.token)) return;
        final StationNow now = timed.now;
        await _startLiveSegment(
          now,
          offsetSec: _liveOffsetFor(now, _monoNow()),
          epoch: epoch,
        );
        return;
      } on LaunchApiException catch (error) {
        if (!_canContinue(epoch)) return;
        if (_isServerGateError(error)) {
          await _handleServerGateError(error);
          return;
        }
      } catch (_) {
        if (!_canContinue(epoch)) return;
      }
      if (!_canContinue(epoch)) return;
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
        await _startFallbackFromClock(epoch: epoch);
        if (_canContinue(epoch) && state.phase == TimelinePhase.buffering) {
          _enterPlaybackError(
            "Couldn't rejoin the backup playlist. Check your connection and try again.",
          );
        }
      } catch (_) {
        if (!_canContinue(epoch)) return;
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
