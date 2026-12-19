import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_config.dart';
import '../api/radio_api.dart';
import '../api/radio_api_exception.dart';
import '../api/radio_api_providers.dart';
import '../models/models.dart';
import '../realtime/room_event.dart';
import '../realtime/room_socket.dart';
import 'room_reducer.dart';
import 'room_state.dart';

typedef RoomClock = DateTime Function();
typedef RoomSocketFactory = RoomSocket Function();

/// Injectable clock used for display projections (defaults to DateTime.now).
final Provider<RoomClock> roomClockProvider = Provider<RoomClock>(
  (Ref ref) => DateTime.now,
);

/// Creates one RoomSocket per connection attempt. Tests override this.
final Provider<RoomSocketFactory> roomSocketFactoryProvider =
    Provider<RoomSocketFactory>((Ref ref) {
      final config = ref.watch(effectiveAppConfigProvider);
      return () => RoomSocket(uri: config.roomSocketUri);
    });

final Provider<RoomReconnectBackoff> roomReconnectBackoffProvider =
    Provider<RoomReconnectBackoff>((Ref ref) => RoomReconnectBackoff());

/// Exponential reconnect backoff: 1s -> 1.5x -> capped at 10s.
class RoomReconnectBackoff {
  RoomReconnectBackoff({
    this.initial = const Duration(seconds: 1),
    this.max = const Duration(seconds: 10),
    this.factor = 1.5,
  }) : _current = initial;

  final Duration initial;
  final Duration max;
  final double factor;
  Duration _current;

  Duration get current => _current;

  /// Returns the delay for this retry, then advances the sequence.
  Duration next() {
    final delay = _current;
    final scaled = (_current.inMicroseconds * factor).round();
    final capped = scaled > max.inMicroseconds ? max.inMicroseconds : scaled;
    _current = Duration(microseconds: capped);
    return delay;
  }

  void reset() {
    _current = initial;
  }
}

/// Single live source for the room.
///
/// Owns the initial GET /state, the WebSocket subscription, reconnect backoff
/// and every room mutation action. It never controls local audio listening.
class RoomController extends Notifier<RoomState> {
  Timer? _ticker;
  Timer? _reconnectTimer;
  RoomSocket? _socket;
  StreamSubscription<RoomEvent>? _eventSub;
  StreamSubscription<Object>? _errorSub;
  Future<void>? _refreshFuture;
  Future<CreateSongRequestResponse>? _pendingAdd;
  bool _started = false;
  bool _disposed = false;
  bool _connecting = false;
  int _connectGeneration = 0;
  DateTime? _lastTickAt;
  late RoomClock _clock;
  late RoomReconnectBackoff _backoff;

  @override
  RoomState build() {
    ref.watch(activeRoomSlugProvider);
    _disposed = false;
    _started = false;
    _connecting = false;
    _connectGeneration = 0;
    _clock = ref.read(roomClockProvider);
    _backoff = ref.read(roomReconnectBackoffProvider)..reset();
    ref.onDispose(_onDispose);

    scheduleMicrotask(() {
      if (!_disposed) unawaited(start());
    });
    return RoomState.initial;
  }

  void _onDispose() {
    _disposed = true;
    _ticker?.cancel();
    _ticker = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;

    final eventSub = _eventSub;
    _eventSub = null;
    if (eventSub != null) unawaited(eventSub.cancel());
    final errorSub = _errorSub;
    _errorSub = null;
    if (errorSub != null) unawaited(errorSub.cancel());
    final socket = _socket;
    _socket = null;
    if (socket != null) unawaited(socket.dispose());
    _socket = null;
  }

  /// Starts the initial GET state -> WebSocket subscription flow.
  ///
  /// Calling it more than once is harmless. The provider also starts itself
  /// after build so widgets can simply watch [roomControllerProvider].
  Future<void> start() async {
    if (_disposed || _started) return;
    _started = true;
    _startTicker();
    await refresh();
  }

  /// Fetches the authoritative snapshot, then ensures a socket connection.
  ///
  /// Any successful fetch also recovers from an earlier initial failure.
  Future<void> refresh() async {
    if (_disposed) return;
    await _refreshState();
    if (_disposed) return;
    _connectOrSchedule();
  }

  Future<void> retry() => refresh();

  Future<void> _refreshState() {
    final existing = _refreshFuture;
    if (existing != null) return existing;
    final future = _performRefresh();
    _refreshFuture = future;
    future.then<void>(
      (_) {
        if (identical(_refreshFuture, future)) _refreshFuture = null;
      },
      onError: (Object error, StackTrace stackTrace) {
        if (identical(_refreshFuture, future)) _refreshFuture = null;
      },
    );
    return future;
  }

  Future<void> _performRefresh() async {
    try {
      final api = await ref.read(radioApiProvider.future);
      if (_disposed) return;
      final snapshot = await api.getState();
      if (_disposed) return;
      _applySnapshot(snapshot);
    } catch (error) {
      if (!_disposed) {
        state = state.copyWith(error: _userMessage(error));
      }
    }
  }

  void _applySnapshot(RoomSnapshotDto snapshot) {
    final current = state.snapshot;
    if (current != null && snapshot.version < current.version) {
      state = state.copyWith(clearError: true);
      return;
    }
    state = state.copyWith(snapshot: snapshot, clearError: true);
    _lastTickAt = _clock();
  }

  void _connectOrSchedule() {
    if (_disposed || !_started || _connecting || _socket != null) return;
    if (state.snapshot != null) {
      _reconnectTimer?.cancel();
      _reconnectTimer = null;
      unawaited(_connectSocket());
    } else {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_disposed ||
        _reconnectTimer != null ||
        _connecting ||
        _socket != null) {
      return;
    }
    final delay = _backoff.next();
    _reconnectTimer = Timer(delay, _handleReconnectTimer);
  }

  void _handleReconnectTimer() {
    _reconnectTimer = null;
    if (_disposed || _connecting || _socket != null) return;
    unawaited(_reconnectNow());
  }

  Future<void> _reconnectNow() async {
    // Reconnect order: refresh state first, then accept a new socket.
    await _refreshState();
    if (_disposed) return;
    _connectOrSchedule();
  }

  Future<void> _connectSocket() async {
    if (_disposed || _connecting || _socket != null) return;
    _connecting = true;
    final generation = ++_connectGeneration;

    final RoomSocket socket;
    try {
      socket = ref.read(roomSocketFactoryProvider)();
    } catch (error) {
      if (_connectGeneration == generation) _connecting = false;
      if (!_disposed) {
        state = state.copyWith(error: _userMessage(error));
        _scheduleReconnect();
      }
      return;
    }

    _socket = socket;
    _eventSub = socket.events.listen(
      (event) {
        if (identical(_socket, socket)) _onRoomEvent(event);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (identical(_socket, socket)) _handleSocketFailure(socket);
      },
      onDone: () {
        if (identical(_socket, socket)) _handleSocketFailure(socket);
      },
    );
    _errorSub = socket.errors.listen((Object error) {
      if (identical(_socket, socket)) _handleSocketFailure(socket);
    });

    try {
      await socket.connect();
    } catch (_) {
      if (identical(_socket, socket)) _handleSocketFailure(socket);
      return;
    } finally {
      if (_connectGeneration == generation) _connecting = false;
    }

    if (_disposed || !identical(_socket, socket)) return;
    state = state.copyWith(
      connection: ConnectionPhase.connected,
      clearError: true,
    );
    _backoff.reset();
  }

  void _handleSocketFailure(RoomSocket socket) {
    if (_disposed || !identical(_socket, socket)) return;
    _socket = null;
    _connecting = false;
    _connectGeneration++;
    final eventSub = _eventSub;
    _eventSub = null;
    if (eventSub != null) unawaited(eventSub.cancel());
    final errorSub = _errorSub;
    _errorSub = null;
    if (errorSub != null) unawaited(errorSub.cancel());
    unawaited(socket.dispose());
    state = state.copyWith(connection: ConnectionPhase.reconnecting);
    _scheduleReconnect();
  }

  void _onRoomEvent(RoomEvent event) {
    if (_disposed) return;
    final reduction = reduceRoomEvent(state, event);
    if (!identical(reduction.state, state)) {
      state = reduction.state;
      if (event is RoomSnapshotEvent ||
          event is RoomStateEvent ||
          event is PlaybackChangedEvent) {
        _lastTickAt = _clock();
      }
    }
    if (reduction.needsRefresh) {
      unawaited(_refreshState());
    }
  }

  void _startTicker() {
    if (_ticker != null || _disposed) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  void _onTick() {
    if (_disposed) return;
    final now = _clock();
    final last = _lastTickAt;
    if (last == null) {
      _lastTickAt = now;
      return;
    }
    final elapsedMs = now.difference(last).inMilliseconds;
    if (elapsedMs < 1000) return;
    final seconds = elapsedMs ~/ 1000;
    _lastTickAt = last.add(Duration(seconds: seconds));
    final next = advanceRoomClock(state, seconds);
    if (!identical(next, state)) state = next;
  }

  Future<RadioApi> _api() {
    if (_disposed) throw StateError('RoomController has been disposed');
    return ref.read(radioApiProvider.future);
  }

  String _userMessage(Object error) => error is RadioApiException
      ? error.userMessage
      : kRadioUnknownErrorMessage;

  Future<TrackDto> pin(String trackId, bool isPinned) async {
    final api = await _api();
    final updated = await api.setTrackPinned(trackId, isPinned);
    if (_disposed) return updated;
    final snapshot = state.snapshot;
    if (snapshot != null) {
      state = state.copyWith(snapshot: snapshot.replaceTrack(updated));
    }
    return updated;
  }

  Future<SetWaitPolicyResponse> setWaitPolicy(
    String requestId,
    WaitPolicy waitPolicy, {
    String? fallbackTrackId,
  }) async {
    final api = await _api();
    final response = await api.setWaitPolicy(
      requestId,
      waitPolicy,
      fallbackTrackId: fallbackTrackId,
    );
    if (_disposed) return response;
    final snapshot = state.snapshot;
    final request = response.request;
    if (snapshot != null && request != null) {
      if (snapshot.generationQueue.any((item) => item.id == request.id)) {
        state = state.copyWith(
          snapshot: snapshot.copyWith(
            generationQueue: snapshot.generationQueue
                .map((item) => item.id == request.id ? request : item)
                .toList(),
          ),
        );
      }
    }
    return response;
  }

  Future<void> cancel(String requestId) async {
    final api = await _api();
    final response = await api.cancelRequest(requestId);
    if (_disposed || !response.ok) return;
    final snapshot = state.snapshot;
    if (snapshot == null) return;
    final remaining = snapshot.generationQueue
        .where((request) => request.id != requestId)
        .toList();
    if (remaining.length == snapshot.generationQueue.length) return;
    state = state.copyWith(
      snapshot: snapshot.copyWith(generationQueue: remaining),
    );
  }

  /// Submits a song request. Concurrent duplicate taps share one in-flight
  /// request (and one Idempotency-Key), so a double tap sends only once.
  Future<CreateSongRequestResponse> add({
    required String prompt,
    String? lyrics,
    String? vocalStyle,
    String? language,
    int? targetDurationSec,
    WaitPolicy? waitPolicy,
    String? idempotencyKey,
  }) {
    final pending = _pendingAdd;
    if (pending != null) return pending;
    final future = _performAdd(
      prompt: prompt,
      lyrics: lyrics,
      vocalStyle: vocalStyle,
      language: language,
      targetDurationSec: targetDurationSec,
      waitPolicy: waitPolicy,
      idempotencyKey: idempotencyKey,
    );
    _pendingAdd = future;
    future.then<void>(
      (_) {
        if (identical(_pendingAdd, future)) _pendingAdd = null;
      },
      onError: (Object error, StackTrace stackTrace) {
        if (identical(_pendingAdd, future)) _pendingAdd = null;
      },
    );
    return future;
  }

  Future<CreateSongRequestResponse> _performAdd({
    required String prompt,
    String? lyrics,
    String? vocalStyle,
    String? language,
    int? targetDurationSec,
    WaitPolicy? waitPolicy,
    String? idempotencyKey,
  }) async {
    final api = await _api();
    final response = await api.submitSongRequest(
      prompt: prompt,
      lyrics: lyrics,
      vocalStyle: vocalStyle,
      language: language,
      targetDurationSec: targetDurationSec,
      waitPolicy: waitPolicy,
      idempotencyKey: idempotencyKey,
    );
    if (!_disposed) await refresh();
    return response;
  }

  Future<CreateSongRequestResponse> regenerate(String trackId) async {
    final api = await _api();
    final response = await api.regenerateTrack(trackId);
    if (!_disposed) await refresh();
    return response;
  }

  Future<PlayCachedResponse> playCached(String trackId) async {
    final api = await _api();
    final response = await api.playCached(trackId);
    if (!_disposed) await refresh();
    return response;
  }

  Future<RoomSnapshotDto> skip() async {
    final api = await _api();
    final snapshot = await api.skip();
    if (!_disposed) _applySnapshot(snapshot);
    return snapshot;
  }

  Future<RoomSnapshotDto> pause() async {
    final api = await _api();
    final snapshot = await api.pause();
    if (!_disposed) _applySnapshot(snapshot);
    return snapshot;
  }

  Future<RoomSnapshotDto> resume() async {
    final api = await _api();
    final snapshot = await api.resume();
    if (!_disposed) _applySnapshot(snapshot);
    return snapshot;
  }

  /// Creates or enters the current session's 1v1 private room.
  Future<CreatePrivateRoomResponse> enterPrivateRoom() async {
    final api = await _api();
    final response = await api.createOrGetPrivateRoom();
    if (_disposed) return response;
    ref.read(activeRoomSlugProvider.notifier).setSlug(response.room.slug);
    return response;
  }

  /// Returns to the default public station room.
  void enterPublicRoom() {
    if (_disposed) return;
    ref.read(activeRoomSlugProvider.notifier).resetToPublic();
  }

  /// Updates private-room audio / ambient / persona / sleep timer settings.
  Future<RoomSnapshotDto> updateSettings(RoomSettingsPatch patch) async {
    final api = await _api();
    final snapshot = await api.updateRoomSettings(patch);
    if (!_disposed) _applySnapshot(snapshot);
    return snapshot;
  }

  void selectTab(int index) {
    if (_disposed) return;
    state = state.copyWith(selectedTab: index);
  }
}

final NotifierProvider<RoomController, RoomState> roomControllerProvider =
    NotifierProvider<RoomController, RoomState>(RoomController.new);

/// Convenience selectors for pages: watch only the slice they need.
final Provider<RoomState> roomStateProvider = Provider<RoomState>(
  (Ref ref) => ref.watch(roomControllerProvider),
);
final Provider<RoomSnapshotDto?> roomSnapshotProvider =
    Provider<RoomSnapshotDto?>(
      (Ref ref) => ref.watch(roomControllerProvider).snapshot,
    );
final Provider<ConnectionPhase> roomConnectionProvider =
    Provider<ConnectionPhase>(
      (Ref ref) => ref.watch(roomControllerProvider).connection,
    );
final Provider<DjState> roomDjStateProvider = Provider<DjState>(
  (Ref ref) => ref.watch(roomControllerProvider).djState,
);
final Provider<String> roomDjTranscriptProvider = Provider<String>(
  (Ref ref) => ref.watch(roomControllerProvider).djTranscript,
);
final Provider<String?> roomErrorProvider = Provider<String?>(
  (Ref ref) => ref.watch(roomControllerProvider).error,
);
final Provider<TrackDto?> currentTrackProvider = Provider<TrackDto?>(
  (Ref ref) => ref.watch(roomControllerProvider).snapshot?.currentTrack,
);
final Provider<PlaybackState> playbackStateProvider = Provider<PlaybackState>(
  (Ref ref) => ref.watch(roomControllerProvider).playbackState,
);
