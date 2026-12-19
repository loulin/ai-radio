import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'launch_api.dart';
import 'launch_json.dart';

// ---------------------------------------------------------------------------
// Server clock: RTT/2 offset estimation over a monotonic timeline
// ---------------------------------------------------------------------------

/// A clock sample mapping server time onto a local monotonic timeline.
///
/// The station returns `server_time_ms` at the midpoint of its handling of
/// `GET /v1/station/now`. We estimate that midpoint at
/// `requestMonotonicMs + RTT / 2`, so the server clock at the response
/// instant is `serverTimeMs + RTT / 2`. Afterwards progress only advances
/// with the local monotonic clock, immune to wall-clock jumps.
@immutable
class ServerClock {
  const ServerClock({
    required this.serverTimeAtAnchorMs,
    required this.anchorMonotonicMs,
    required this.rttMs,
    required this.synced,
  });

  /// Server time estimated at [anchorMonotonicMs] (the response instant).
  final int serverTimeAtAnchorMs;

  /// Local monotonic reading when the response arrived.
  final int anchorMonotonicMs;

  /// Measured round-trip time in milliseconds.
  final int rttMs;

  /// Whether this clock came from a real server sample.
  final bool synced;

  factory ServerClock.fromSample({
    required int serverTimeMs,
    required int requestMonotonicMs,
    required int responseMonotonicMs,
  }) {
    final int rttMs = math.max(0, responseMonotonicMs - requestMonotonicMs);
    final int halfRttMs = (rttMs / 2).round();
    return ServerClock(
      serverTimeAtAnchorMs: serverTimeMs + halfRttMs,
      anchorMonotonicMs: responseMonotonicMs,
      rttMs: rttMs,
      synced: true,
    );
  }

  /// Unsynced clocks report `serverNowMs = wallNowMs`, used by fallback
  /// playback before any live sample exists.
  const ServerClock.unsynced()
    : serverTimeAtAnchorMs = 0,
      anchorMonotonicMs = 0,
      rttMs = 0,
      synced = false;

  int serverNowMs({required int monotonicNowMs, required int wallNowMs}) {
    if (!synced) return wallNowMs;
    final int elapsed = math.max(0, monotonicNowMs - anchorMonotonicMs);
    return serverTimeAtAnchorMs + elapsed;
  }
}

// ---------------------------------------------------------------------------
// Virtual timeline progress
// ---------------------------------------------------------------------------

/// Position within the current segment at a server instant, clamped to
/// `[0, durationSec]`.
double timelinePositionSec({
  required int serverNowMs,
  required int startedAtMs,
  required double durationSec,
}) {
  if (durationSec <= 0) return 0;
  final double raw = (serverNowMs - startedAtMs) / 1000.0;
  return raw.clamp(0.0, durationSec).toDouble();
}

/// Advances a locally-anchored playback position by elapsed monotonic time.
double advancePositionSec({
  required double startPositionSec,
  required int elapsedMonoMs,
  required double durationSec,
}) {
  if (durationSec <= 0) return 0;
  final double raw =
      startPositionSec + math.max(0, elapsedMonoMs) / 1000.0;
  return raw.clamp(0.0, durationSec).toDouble();
}

double progressFraction(double positionSec, double durationSec) {
  if (durationSec <= 0) return 0;
  return (positionSec / durationSec).clamp(0.0, 1.0).toDouble();
}

/// Clamps a user-dragged seek target into the playable range.
double clampSeekSec(double targetSec, double durationSec) {
  if (durationSec <= 0) return 0;
  return targetSec.clamp(0.0, durationSec).toDouble();
}

/// True when the local cursor has reached the end of the segment (within a
/// small tolerance used to accept a boundary slightly before the server's
/// clock ticks over).
bool isAtTrackBoundary(
  double positionSec,
  double durationSec, {
  double toleranceSec = 0.35,
}) {
  if (durationSec <= 0) return true;
  return positionSec >= durationSec - toleranceSec;
}

String formatTimelineTime(double seconds) {
  final double safe = seconds.isFinite && seconds > 0 ? seconds : 0;
  final int total = safe.floor();
  final int minutes = total ~/ 60;
  final int secs = total % 60;
  return '$minutes:${secs.toString().padLeft(2, '0')}';
}

// ---------------------------------------------------------------------------
// Schedule-version / track-boundary decision
// ---------------------------------------------------------------------------

enum TimelineDecisionAction { keepTrack, switchTrack }

/// Result of comparing a polled `/v1/station/now` with the local cursor.
///
/// The server guarantees dynamic changes only affect segments *after* the
/// current one. Therefore a mid-track poll with the same track id never
/// restarts audio and never applies a new schedule version early; it only
/// records the pending version (and updated next-track details). A new
/// schedule version is applied when the track switches at the boundary.
@immutable
class TimelineDecision {
  const TimelineDecision.keepTrack({
    required this.appliedScheduleVersion,
    required this.pendingScheduleVersion,
  }) : action = TimelineDecisionAction.keepTrack,
       target = null;

  const TimelineDecision.switchTrack({
    required StationNow this.target,
    required this.appliedScheduleVersion,
  }) : action = TimelineDecisionAction.switchTrack,
       pendingScheduleVersion = null;

  final TimelineDecisionAction action;

  /// Schedule version safe to expose for the current segment.
  final int appliedScheduleVersion;

  /// Newer version observed mid-track that will take effect at the boundary.
  final int? pendingScheduleVersion;

  /// The incoming snapshot to switch to; only set for [switchTrack].
  final StationNow? target;

  bool get switchesTrack => action == TimelineDecisionAction.switchTrack;
}

/// Decides how a polled [incoming] `now` snapshot affects the local cursor.
///
/// - Different track id: the boundary has passed server-side, switch at the
///   incoming offset and adopt its schedule version.
/// - Same track id: keep playing untouched. A newer schedule version is only
///   remembered as pending; [localPositionSec]/[localDurationSec] are used to
///   confirm we are mid-track (the caller handles completion separately).
TimelineDecision decideTimelineUpdate({
  required String currentTrackId,
  required int currentScheduleVersion,
  required double localPositionSec,
  required double localDurationSec,
  required StationNow incoming,
}) {
  if (incoming.track.id != currentTrackId) {
    return TimelineDecision.switchTrack(
      target: incoming,
      appliedScheduleVersion: incoming.scheduleVersion,
    );
  }
  final bool hasNewVersion = incoming.scheduleVersion > currentScheduleVersion;
  return TimelineDecision.keepTrack(
    appliedScheduleVersion: currentScheduleVersion,
    pendingScheduleVersion: hasNewVersion ? incoming.scheduleVersion : null,
  );
}

/// At the completion boundary, returns the pending snapshot when it already
/// describes a different track. Returns null when the caller must refetch
/// `now` to learn the next segment.
StationNow? selectBoundarySegment({
  required String currentTrackId,
  required StationNow? pendingNow,
}) {
  if (pendingNow == null) return null;
  if (pendingNow.track.id == currentTrackId) return null;
  return pendingNow;
}

// ---------------------------------------------------------------------------
// Fallback playlist: cyclic virtual timeline manifest
// ---------------------------------------------------------------------------

@immutable
class FallbackTrack {
  const FallbackTrack({
    required this.id,
    required this.title,
    required this.caption,
    required this.durationSec,
    required this.isAiGenerated,
    required this.audioPath,
  });

  final String id;
  final String title;
  final String caption;
  final double durationSec;
  final bool isAiGenerated;
  final String audioPath;

  int get durationMs => (durationSec * 1000).round();

  factory FallbackTrack.fromJson(Object? raw, int index) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'tracks[$index]');
    final Object? duration = map['duration_sec'];
    if (duration is! num || !duration.isFinite || duration <= 0) {
      throw FormatException('tracks[$index].duration_sec must be positive');
    }
    final String id = launchJsonString(map, 'id', path: 'tracks[$index]');
    final String title = launchJsonString(map, 'title', path: 'tracks[$index]');
    final String audioPath = launchJsonString(
      map,
      'audio_path',
      path: 'tracks[$index]',
    );
    if (id.trim().isEmpty || title.trim().isEmpty || audioPath.trim().isEmpty) {
      throw FormatException('tracks[$index] has an empty required field');
    }
    return FallbackTrack(
      id: id,
      title: title,
      caption: launchJsonOptionalString(
            map,
            'caption',
            path: 'tracks[$index]',
          ) ??
          '',
      durationSec: duration.toDouble(),
      isAiGenerated:
          launchJsonOptionalBool(
            map,
            'is_ai_generated',
            path: 'tracks[$index]',
          ) ??
          true,
      audioPath: audioPath,
    );
  }
}

/// Snapshot of the station playlist used when `/v1/station/now` is unreachable.
@immutable
class FallbackManifest {
  const FallbackManifest({
    required this.schemaVersion,
    required this.scheduleVersion,
    required this.epochMs,
    required this.gapMs,
    required this.tracks,
    required this.generatedAtMs,
  });

  final int schemaVersion;
  final int scheduleVersion;
  final int epochMs;
  final int gapMs;
  final List<FallbackTrack> tracks;
  final int generatedAtMs;

  int get cycleDurationMs {
    int total = gapMs * tracks.length;
    for (final FallbackTrack track in tracks) {
      total += track.durationMs;
    }
    return total;
  }

  factory FallbackManifest.parse(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'fallback_manifest');
    final int schemaVersion = launchJsonOptionalInt(map, 'schema_version') ?? 1;
    if (schemaVersion != 1) {
      throw const FormatException('fallback_manifest.schema_version must be 1');
    }
    final List<dynamic> rawTracks = launchJsonList(map, 'tracks');
    if (rawTracks.isEmpty) {
      throw const FormatException('fallback_manifest.tracks must not be empty');
    }
    final List<FallbackTrack> tracks = <FallbackTrack>[
      for (int i = 0; i < rawTracks.length; i++)
        FallbackTrack.fromJson(rawTracks[i], i),
    ];
    final int gapMs = launchJsonOptionalInt(map, 'gap_ms') ?? 0;
    if (gapMs < 0) {
      throw const FormatException('fallback_manifest.gap_ms must not be negative');
    }
    return FallbackManifest(
      schemaVersion: schemaVersion,
      scheduleVersion: launchJsonOptionalInt(map, 'schedule_version') ?? 0,
      epochMs: launchJsonOptionalInt(map, 'epoch_ms') ?? 0,
      gapMs: gapMs,
      tracks: List<FallbackTrack>.unmodifiable(tracks),
      generatedAtMs: launchJsonOptionalTimestampMs(map, 'generated_at'),
    );
  }

  /// Computes the track and offset playing at [nowMs] on the cyclic timeline.
  FallbackCursor? cursorAt(int nowMs) {
    if (tracks.isEmpty) return null;
    final int cycleMs = cycleDurationMs;
    if (cycleMs <= 0) return null;
    final int delta = nowMs - epochMs;
    final int cycleIndex = (delta / cycleMs).floor();
    int elapsed = delta - cycleIndex * cycleMs;
    if (elapsed < 0) elapsed += cycleMs;

    for (int i = 0; i < tracks.length; i++) {
      final FallbackTrack track = tracks[i];
      if (elapsed < track.durationMs) {
        return FallbackCursor(
          trackIndex: i,
          track: track,
          nextTrack: tracks[(i + 1) % tracks.length],
          cycleIndex: cycleIndex,
          offsetSec: elapsed / 1000.0,
          inGap: false,
          gapRemainingMs: 0,
        );
      }
      elapsed -= track.durationMs;
      if (elapsed < gapMs) {
        final int nextIndex = (i + 1) % tracks.length;
        return FallbackCursor(
          trackIndex: nextIndex,
          track: tracks[nextIndex],
          nextTrack: tracks[(nextIndex + 1) % tracks.length],
          cycleIndex: cycleIndex,
          offsetSec: 0,
          inGap: true,
          gapRemainingMs: gapMs - elapsed,
        );
      }
      elapsed -= gapMs;
    }

    // Defensive fallback for rounding at the very end of the cycle.
    return FallbackCursor(
      trackIndex: 0,
      track: tracks.first,
      nextTrack: tracks.length > 1 ? tracks[1] : tracks.first,
      cycleIndex: cycleIndex + 1,
      offsetSec: 0,
      inGap: false,
      gapRemainingMs: 0,
    );
  }
}

int launchJsonOptionalTimestampMs(Map<String, dynamic> map, String key) {
  final Object? value = map[key];
  if (value == null) return 0;
  return launchJsonTimestampMs(map, key);
}

@immutable
class FallbackCursor {
  const FallbackCursor({
    required this.trackIndex,
    required this.track,
    required this.nextTrack,
    required this.cycleIndex,
    required this.offsetSec,
    required this.inGap,
    required this.gapRemainingMs,
  });

  final int trackIndex;
  final FallbackTrack track;
  final FallbackTrack nextTrack;
  final int cycleIndex;
  final double offsetSec;

  /// True while waiting in the configured gap between tracks.
  final bool inGap;
  final int gapRemainingMs;

  double get durationSec => track.durationSec;
}
