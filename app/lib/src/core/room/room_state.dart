import '../models/models.dart';

/// Transport phase of the control-plane room subscription.
enum ConnectionPhase { connecting, connected, reconnecting }

/// Everything the UI needs to render the live room.
///
/// The snapshot is null until the first REST or WebSocket snapshot arrives.
/// DJ state and transcript are separate because the snapshot DTO does not
/// carry them; they are updated by `dj.status_changed`.
class RoomState {
  const RoomState({
    this.snapshot,
    this.connection = ConnectionPhase.connecting,
    this.djState = DjState.idle,
    this.djTranscript = '',
    this.selectedTab = 0,
    this.error,
  });

  static const RoomState initial = RoomState();

  final RoomSnapshotDto? snapshot;
  final ConnectionPhase connection;
  final DjState djState;
  final String djTranscript;
  final int selectedTab;

  /// Last user-facing error message from a state fetch (null after success).
  final String? error;

  bool get hasSnapshot => snapshot != null;
  bool get isConnected => connection == ConnectionPhase.connected;
  bool get isReconnecting => connection == ConnectionPhase.reconnecting;

  /// True before the first snapshot has arrived.
  bool get isLoading => snapshot == null;

  PlaybackState get playbackState =>
      snapshot?.playbackState ?? PlaybackState.idle;

  TrackDto? get currentTrack => snapshot?.currentTrack;

  SongRequestDto? get currentRequest {
    final currentSnapshot = snapshot;
    if (currentSnapshot == null || currentSnapshot.generationQueue.isEmpty) {
      return null;
    }
    return currentSnapshot.generationQueue.first;
  }

  /// Alias for [connection], kept for consumers that use "status" terminology.
  ConnectionPhase get connectionStatus => connection;

  /// Alias for [error].
  String? get errorMessage => error;

  RoomState copyWith({
    RoomSnapshotDto? snapshot,
    ConnectionPhase? connection,
    DjState? djState,
    String? djTranscript,
    int? selectedTab,
    String? error,
    bool clearError = false,
  }) {
    return RoomState(
      snapshot: snapshot ?? this.snapshot,
      connection: connection ?? this.connection,
      djState: djState ?? this.djState,
      djTranscript: djTranscript ?? this.djTranscript,
      selectedTab: selectedTab ?? this.selectedTab,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Convenience read helpers for widgets that watch [RoomState].
extension RoomStateX on RoomState {
  bool get hasActiveRequest =>
      snapshot?.generationQueue.any((request) => request.isActive) ?? false;
}
