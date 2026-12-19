import '../models/models.dart';
import '../realtime/room_event.dart';
import 'room_state.dart';

/// Result of applying one event: the next state and whether a GET /state
/// repair fetch is needed (for a request not present in the local queue).
class RoomReduction {
  const RoomReduction(this.state, {this.needsRefresh = false});

  final RoomState state;
  final bool needsRefresh;
}

/// Applies one validated room event with version ordering.
///
/// Snapshot versions are compared against `snapshot.version`. Events older
/// than the current snapshot version are ignored. A snapshot replaces the
/// whole snapshot, other events replace exactly the fields they own.
RoomReduction reduceRoomEvent(RoomState state, RoomEvent event) {
  if (event is RoomSnapshotEvent) {
    final current = state.snapshot;
    if (current != null && event.snapshot.version < current.version) {
      return RoomReduction(state);
    }
    return RoomReduction(
      state.copyWith(snapshot: event.snapshot, clearError: true),
    );
  }

  final snapshot = state.snapshot;

  if (event is RoomStateEvent) {
    final current = state.snapshot;
    if (current != null && event.snapshot.version < current.version) {
      return RoomReduction(state);
    }
    return RoomReduction(
      state.copyWith(snapshot: event.snapshot, clearError: true),
    );
  }

  if (event is DjStatusChangedEvent) {
    if (snapshot != null && event.version < snapshot.version) {
      return RoomReduction(state);
    }
    final transcript = event.transcript.trim().isEmpty
        ? state.djTranscript
        : event.transcript;
    return RoomReduction(
      state.copyWith(djState: event.djState, djTranscript: transcript),
    );
  }

  if (snapshot == null) {
    // A partial event before the initial snapshot cannot be merged. Trigger a
    // repair fetch rather than inventing snapshot fields.
    return RoomReduction(state, needsRefresh: true);
  }
  if (event.version < snapshot.version) {
    return RoomReduction(state);
  }

  if (event is PlaybackChangedEvent) {
    return RoomReduction(
      state.copyWith(
        snapshot: snapshot.copyWith(
          version: event.version,
          playbackState: event.playbackState,
          currentTrack: event.currentTrack,
          playbackStartedAt: event.playbackStartedAt,
          elapsedSeconds: 0,
          nextTrack: event.nextTrack,
        ),
      ),
    );
  }

  if (event is QueueUpdatedEvent) {
    return RoomReduction(
      state.copyWith(
        snapshot: snapshot.copyWith(
          version: event.version,
          playQueue: event.playQueue,
          generationQueue: event.generationQueue,
        ),
      ),
    );
  }

  if (event is RoomMicChangedEvent) {
    return RoomReduction(
      state.copyWith(
        snapshot: snapshot.copyWith(
          version: event.version,
          mic: MicStateDto(
            holderSessionId: event.holderSessionId,
            expiresAt: event.expiresAt,
          ),
        ),
      ),
    );
  }

  if (event is RequestStatusChangedEvent) {
    final index = snapshot.generationQueue.indexWhere(
      (request) => request.id == event.requestId,
    );
    if (index < 0) {
      // The local generation queue does not know this request: let the
      // controller perform one GET /state repair.
      return RoomReduction(state, needsRefresh: true);
    }
    var updated = snapshot.generationQueue[index].copyWith(
      status: event.status,
    );
    if (event.hasEtaSeconds) {
      updated = updated.copyWith(etaSeconds: event.etaSeconds);
    }
    if (event.resultTrackId != null) {
      updated = updated.copyWith(resultTrackId: event.resultTrackId);
    }
    final queue = List<SongRequestDto>.of(snapshot.generationQueue);
    queue[index] = updated;
    return RoomReduction(
      state.copyWith(
        snapshot: snapshot.copyWith(
          version: event.version,
          generationQueue: queue,
        ),
      ),
    );
  }

  // Exhaustive over the sealed RoomEvent hierarchy.
  return RoomReduction(state);
}

/// Local one-second display clock projection.
///
/// While `playing`, elapsed seconds advance and cap at the current track
/// duration. In every other playback state elapsed stays at the snapshot
/// value. ETA seconds for generation requests decrease to zero (never
/// negative) in all states. The snapshot version is unchanged.
RoomState advanceRoomClock(RoomState state, int deltaSeconds) {
  if (deltaSeconds <= 0) return state;
  final snapshot = state.snapshot;
  if (snapshot == null) return state;

  var elapsed = snapshot.elapsedSeconds;
  final track = snapshot.currentTrack;
  if (snapshot.playbackState == PlaybackState.playing && track != null) {
    final cap = track.durationSec;
    var next = elapsed + deltaSeconds;
    if (next > cap) next = cap;
    if (next < 0) next = 0;
    elapsed = next;
  }

  var queueChanged = false;
  final queue = <SongRequestDto>[];
  for (final request in snapshot.generationQueue) {
    final eta = request.etaSeconds;
    if (eta == null || eta <= 0) {
      queue.add(request);
      continue;
    }
    final nextEta = eta - deltaSeconds;
    queueChanged = true;
    queue.add(request.copyWith(etaSeconds: nextEta < 0 ? 0 : nextEta));
  }

  if (elapsed == snapshot.elapsedSeconds && !queueChanged) return state;
  return state.copyWith(
    snapshot: snapshot.copyWith(
      elapsedSeconds: elapsed,
      generationQueue: queue,
    ),
  );
}
