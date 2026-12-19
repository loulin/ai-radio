import 'package:ai_radio/src/core/launch/launch_api.dart';
import 'package:ai_radio/src/core/launch/timeline_math.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/launch_fixtures.dart';

void main() {
  group('ServerClock', () {
    test(
      'estimates server time at the RTT midpoint and advances monotonically',
      () {
        final ServerClock clock = ServerClock.fromSample(
          serverTimeMs: 5000,
          requestMonotonicMs: 1000,
          responseMonotonicMs: 1200,
        );
        expect(clock.synced, isTrue);
        expect(clock.rttMs, 200);
        expect(clock.anchorMonotonicMs, 1200);
        expect(clock.serverTimeAtAnchorMs, 5100);
        expect(
          clock.serverNowMs(monotonicNowMs: 1200, wallNowMs: 999999),
          5100,
        );
        expect(
          clock.serverNowMs(monotonicNowMs: 1500, wallNowMs: 999999),
          5400,
        );
        // Monotonic time before the anchor never moves backwards.
        expect(clock.serverNowMs(monotonicNowMs: 1000, wallNowMs: 1), 5100);
        // Wall clock jumps do not affect a synced clock.
        expect(clock.serverNowMs(monotonicNowMs: 1500, wallNowMs: 1), 5400);
      },
    );

    test('unsynced clock uses wall time', () {
      const ServerClock clock = ServerClock.unsynced();
      expect(clock.synced, isFalse);
      expect(clock.serverNowMs(monotonicNowMs: 100, wallNowMs: 123456), 123456);
    });
  });

  group('Timeline position helpers', () {
    test('position clamps to the track duration', () {
      expect(
        timelinePositionSec(
          serverNowMs: 14000,
          startedAtMs: 10000,
          durationSec: 10,
        ),
        closeTo(4.0, 0.0001),
      );
      expect(
        timelinePositionSec(
          serverNowMs: 9000,
          startedAtMs: 10000,
          durationSec: 10,
        ),
        0,
      );
      expect(
        timelinePositionSec(
          serverNowMs: 30000,
          startedAtMs: 10000,
          durationSec: 10,
        ),
        10,
      );
      expect(
        timelinePositionSec(
          serverNowMs: 14000,
          startedAtMs: 10000,
          durationSec: 0,
        ),
        0,
      );
    });

    test('advancePositionSec is monotonic and clamps', () {
      expect(
        advancePositionSec(
          startPositionSec: 10,
          elapsedMonoMs: 1500,
          durationSec: 100,
        ),
        closeTo(11.5, 0.0001),
      );
      expect(
        advancePositionSec(
          startPositionSec: 10,
          elapsedMonoMs: -500,
          durationSec: 100,
        ),
        closeTo(10.0, 0.0001),
      );
      expect(
        advancePositionSec(
          startPositionSec: 99.5,
          elapsedMonoMs: 5000,
          durationSec: 100,
        ),
        100,
      );
    });

    test('progress, seek clamp and boundary tolerance', () {
      expect(progressFraction(50, 200), 0.25);
      expect(progressFraction(0, 0), 0);
      expect(progressFraction(300, 200), 1.0);
      expect(clampSeekSec(-5, 100), 0);
      expect(clampSeekSec(120, 100), 100);
      expect(clampSeekSec(42, 100), 42);
      expect(isAtTrackBoundary(99.8, 100), isTrue);
      expect(isAtTrackBoundary(99.0, 100), isFalse);
      expect(isAtTrackBoundary(100, 0), isTrue);
    });

    test('formatTimelineTime renders m:ss with safe defaults', () {
      expect(formatTimelineTime(0), '0:00');
      expect(formatTimelineTime(-4), '0:00');
      expect(formatTimelineTime(5.9), '0:05');
      expect(formatTimelineTime(65), '1:05');
      expect(formatTimelineTime(209.37), '3:29');
      expect(formatTimelineTime(double.nan), '0:00');
      expect(formatTimelineTime(double.infinity), '0:00');
    });
  });

  group('Timeline decision', () {
    final StationNow first = StationNow.fromJson(
      nowJson(
        trackId: 'track-a',
        scheduleVersion: 42,
        offsetSec: 50,
        nextTitle: 'Paper Lanterns',
      ),
    );

    test(
      'mid-track poll with a new schedule_version keeps playing the same track',
      () {
        final StationNow incoming = StationNow.fromJson(
          nowJson(
            trackId: 'track-a',
            scheduleVersion: 43,
            offsetSec: 65,
            nextTitle: 'New Upcoming Song',
          ),
        );
        final TimelineDecision decision = decideTimelineUpdate(
          currentTrackId: 'track-a',
          currentScheduleVersion: 42,
          localPositionSec: 65,
          localDurationSec: 200,
          incoming: incoming,
        );
        expect(decision.action, TimelineDecisionAction.keepTrack);
        expect(decision.switchesTrack, isFalse);
        expect(decision.target, isNull);
        expect(decision.appliedScheduleVersion, 42);
        expect(decision.pendingScheduleVersion, 43);
      },
    );

    test('same track and same version has no pending version', () {
      final TimelineDecision decision = decideTimelineUpdate(
        currentTrackId: 'track-a',
        currentScheduleVersion: 42,
        localPositionSec: 20,
        localDurationSec: 200,
        incoming: first,
      );
      expect(decision.switchesTrack, isFalse);
      expect(decision.appliedScheduleVersion, 42);
      expect(decision.pendingScheduleVersion, isNull);
    });

    test(
      'an older schedule_version never moves the applied version backwards',
      () {
        final StationNow older = StationNow.fromJson(
          nowJson(trackId: 'track-a', scheduleVersion: 40),
        );
        final TimelineDecision decision = decideTimelineUpdate(
          currentTrackId: 'track-a',
          currentScheduleVersion: 42,
          localPositionSec: 20,
          localDurationSec: 200,
          incoming: older,
        );
        expect(decision.switchesTrack, isFalse);
        expect(decision.appliedScheduleVersion, 42);
        expect(decision.pendingScheduleVersion, isNull);
      },
    );

    test(
      'a different track switches and applies the incoming schedule version',
      () {
        final StationNow incoming = StationNow.fromJson(
          nowJson(
            trackId: 'track-b',
            title: 'Paper Lanterns',
            scheduleVersion: 44,
            offsetSec: 3,
          ),
        );
        final TimelineDecision decision = decideTimelineUpdate(
          currentTrackId: 'track-a',
          currentScheduleVersion: 42,
          localPositionSec: 199,
          localDurationSec: 200,
          incoming: incoming,
        );
        expect(decision.action, TimelineDecisionAction.switchTrack);
        expect(decision.switchesTrack, isTrue);
        expect(decision.target, same(incoming));
        expect(decision.appliedScheduleVersion, 44);
        expect(decision.pendingScheduleVersion, isNull);
      },
    );

    test(
      'pending snapshot only drives a switch when it names another track',
      () {
        expect(
          selectBoundarySegment(currentTrackId: 'track-a', pendingNow: first),
          isNull,
        );
        final StationNow next = StationNow.fromJson(
          nowJson(
            trackId: 'track-b',
            title: 'Paper Lanterns',
            scheduleVersion: 44,
          ),
        );
        expect(
          selectBoundarySegment(currentTrackId: 'track-a', pendingNow: next),
          same(next),
        );
        expect(
          selectBoundarySegment(currentTrackId: 'track-a', pendingNow: null),
          isNull,
        );
      },
    );
  });

  group('FallbackManifest cycle', () {
    test('computes the active track and offset across cycles', () {
      final FallbackManifest manifest = FallbackManifest.parse(
        fallbackManifestJson(epochMs: 100000),
      );
      // Cycle: A 0–10s, B 10–30s, total 30s.
      final FallbackCursor atStart = manifest.cursorAt(100000)!;
      expect(atStart.track.id, 'fallback-a');
      expect(atStart.trackIndex, 0);
      expect(atStart.cycleIndex, 0);
      expect(atStart.offsetSec, 0);
      expect(atStart.inGap, isFalse);
      expect(atStart.nextTrack.id, 'fallback-b');

      final FallbackCursor aLate = manifest.cursorAt(100000 + 9500)!;
      expect(aLate.track.id, 'fallback-a');
      expect(aLate.offsetSec, closeTo(9.5, 0.0001));

      final FallbackCursor bStart = manifest.cursorAt(100000 + 10000)!;
      expect(bStart.track.id, 'fallback-b');
      expect(bStart.trackIndex, 1);
      expect(bStart.offsetSec, 0);
      expect(bStart.durationSec, 20.0);
      expect(bStart.nextTrack.id, 'fallback-a');

      final FallbackCursor bMid = manifest.cursorAt(100000 + 25000)!;
      expect(bMid.track.id, 'fallback-b');
      expect(bMid.offsetSec, closeTo(15.0, 0.0001));

      final FallbackCursor nextCycle = manifest.cursorAt(
        100000 + 30000 + 2000,
      )!;
      expect(nextCycle.track.id, 'fallback-a');
      expect(nextCycle.cycleIndex, 1);
      expect(nextCycle.offsetSec, closeTo(2.0, 0.0001));

      final FallbackCursor farFuture = manifest.cursorAt(
        100000 + 30000 * 12 + 12000,
      )!;
      expect(farFuture.track.id, 'fallback-b');
      expect(farFuture.cycleIndex, 12);
      expect(farFuture.offsetSec, closeTo(2.0, 0.0001));
    });

    test('handles gaps between tracks with inGap and gapRemainingMs', () {
      final FallbackManifest manifest = FallbackManifest.parse(
        fallbackManifestJson(epochMs: 0, gapMs: 2000),
      );
      // Cycle: A 0–10s, gap 10–12s, B 12–32s, gap 32–34s.
      expect(manifest.cycleDurationMs, 34000);
      final FallbackCursor gap = manifest.cursorAt(10500)!;
      expect(gap.inGap, isTrue);
      expect(gap.track.id, 'fallback-b');
      expect(gap.offsetSec, 0);
      expect(gap.gapRemainingMs, 1500);

      final FallbackCursor b = manifest.cursorAt(13100)!;
      expect(b.inGap, isFalse);
      expect(b.track.id, 'fallback-b');
      expect(b.offsetSec, closeTo(1.1, 0.0001));

      final FallbackCursor wrapGap = manifest.cursorAt(33000)!;
      expect(wrapGap.inGap, isTrue);
      expect(wrapGap.track.id, 'fallback-a');
      expect(wrapGap.gapRemainingMs, 1000);
    });

    test('single-track manifests loop on the same track', () {
      final FallbackManifest manifest = FallbackManifest.parse(
        fallbackManifestJson(
          epochMs: 0,
          tracks: <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'only',
              'title': 'Only One',
              'caption': '',
              'duration_sec': 10.0,
              'is_ai_generated': true,
              'audio_path': '/tracks/only.m4a',
            },
          ],
        ),
      );
      final FallbackCursor cursor = manifest.cursorAt(25000)!;
      expect(cursor.track.id, 'only');
      expect(cursor.nextTrack.id, 'only');
      expect(cursor.offsetSec, closeTo(5.0, 0.0001));
      expect(cursor.cycleIndex, 2);
    });

    test('rejects malformed fallback manifests', () {
      expect(
        () => FallbackManifest.parse(
          fallbackManifestJson(tracks: <Map<String, dynamic>>[]),
        ),
        throwsFormatException,
      );
      expect(
        () => FallbackManifest.parse(
          fallbackManifestJson()..['schema_version'] = 2,
        ),
        throwsFormatException,
      );
      expect(
        () => FallbackManifest.parse(
          fallbackManifestJson(
            tracks: <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'bad',
                'title': 'Bad duration',
                'caption': '',
                'duration_sec': 0,
                'is_ai_generated': true,
                'audio_path': '/tracks/bad.m4a',
              },
            ],
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => FallbackManifest.parse(fallbackManifestJson()..remove('tracks')),
        throwsFormatException,
      );
    });
  });
}
