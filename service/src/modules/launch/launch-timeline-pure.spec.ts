import {
  buildEligibleFallbackCycle,
  buildFallbackCycle,
  computeOffsetSec,
  durationMsFromSec,
  findCurrentSegment,
  planSchedule,
  reschedulePlan,
  type ExistingSegment,
  type ScheduledTrack,
  type UpcomingEntry,
} from './launch-timeline-pure';

const rotation: ScheduledTrack[] = [
  { id: 'a', durationMs: 100_000 },
  { id: 'b', durationMs: 200_000 },
  { id: 'c', durationMs: 300_000 },
];

describe('timeline time math', () => {
  it('computes offset clamped to [0, duration]', () => {
    expect(computeOffsetSec(1_000_000, 1_000_000, 210_000)).toBe(0);
    expect(computeOffsetSec(1_052_000, 1_000_000, 210_000)).toBe(52);
    expect(computeOffsetSec(1_052_123, 1_000_000, 210_000)).toBe(52.123);
    expect(computeOffsetSec(2_000_000, 1_000_000, 210_000)).toBe(210);
    expect(computeOffsetSec(900_000, 1_000_000, 210_000)).toBe(0);
    expect(computeOffsetSec(1_000_000, 1_000_000, 0)).toBe(0);
  });

  it('finds the active segment with half-open [start, end) boundaries', () => {
    const segments = [
      { startedAtMs: 1000, endsAtMs: 2000, id: 'one' },
      { startedAtMs: 2000, endsAtMs: 3000, id: 'two' },
    ];
    expect(findCurrentSegment(segments, 999)).toBeNull();
    expect(findCurrentSegment(segments, 1000)?.id).toBe('one');
    expect(findCurrentSegment(segments, 1999)?.id).toBe('one');
    expect(findCurrentSegment(segments, 2000)?.id).toBe('two');
    expect(findCurrentSegment(segments, 3000)).toBeNull();
  });

  it('converts seconds to integer milliseconds', () => {
    expect(durationMsFromSec(209.37)).toBe(209370);
    expect(durationMsFromSec(Number.NaN)).toBe(1);
    expect(durationMsFromSec(-5)).toBe(1);
  });
});

describe('timeline scheduling semantics', () => {
  it('plans contiguous segments with no gaps or overlaps and deterministic rotation', () => {
    const upcoming: UpcomingEntry[] = [
      { id: 'u1', trackId: 'b', durationMs: 200_000 },
      { id: 'u2', trackId: 'x', durationMs: 150_000 },
    ];
    const planned = planSchedule({
      startMs: 10_000,
      rotation,
      rotationStartIndex: 0,
      upcoming,
      segmentCount: 7,
      scheduleVersion: 5,
    });
    expect(planned.map((s) => s.trackId)).toEqual(['b', 'x', 'a', 'c', 'a', 'c', 'a']);
    expect(planned[0]).toMatchObject({ upcomingId: 'u1', startedAtMs: 10_000, endsAtMs: 210_000 });
    expect(planned[1]).toMatchObject({ upcomingId: 'u2', startedAtMs: 210_000, endsAtMs: 360_000 });
    expect(planned[2]).toMatchObject({ upcomingId: null, startedAtMs: 360_000, endsAtMs: 460_000 });
    for (let i = 1; i < planned.length; i += 1) {
      expect(planned[i].startedAtMs).toBe(planned[i - 1].endsAtMs);
      expect(planned[i].endsAtMs - planned[i].startedAtMs).toBe(planned[i].durationMs);
    }
    expect(planned.every((s) => s.scheduleVersion === 5)).toBe(true);
  });

  it('continues rotation from rotationStartIndex and wraps', () => {
    const planned = planSchedule({
      startMs: 0,
      rotation,
      rotationStartIndex: 2,
      upcoming: [],
      segmentCount: 4,
      scheduleVersion: 1,
    });
    expect(planned.map((s) => s.trackId)).toEqual(['c', 'a', 'b', 'c']);
  });

  it('waits for an upcoming track that would also be next in rotation', () => {
    const planned = planSchedule({
      startMs: 0,
      rotation,
      rotationStartIndex: 0,
      upcoming: [{ id: 'u1', trackId: 'b', durationMs: 200_000 }],
      segmentCount: 4,
      scheduleVersion: 2,
    });
    expect(planned.map((s) => s.trackId)).toEqual(['b', 'a', 'c', 'a']);
  });

  it('keeps the current segment and version while rebuilding only future segments', () => {
    const existing: ExistingSegment[] = [
      { trackId: 'z', upcomingId: null, startedAtMs: 1000, endsAtMs: 2000, durationMs: 1000, scheduleVersion: 1 },
      { trackId: 'a', upcomingId: null, startedAtMs: 2000, endsAtMs: 3000, durationMs: 1000, scheduleVersion: 1 },
    ];
    // now=1500: 'z' is playing (started in previous window); future 'a' must be replaced.
    const plan = reschedulePlan({
      nowMs: 1500,
      existing,
      scheduleVersion: 7,
      rotation,
      upcoming: [{ id: 'u1', trackId: 'c', durationMs: 300_000 }],
      segmentCount: 3,
    });
    expect(plan.keptCurrent).toBe(existing[0]);
    expect(plan.baseMs).toBe(2000);
    expect(plan.newVersion).toBe(8);
    expect(plan.planned.every((segment) => segment.scheduleVersion === 8)).toBe(true);
    expect(plan.planned[0].startedAtMs).toBe(2000);
    expect(plan.planned[0].trackId).toBe('c');
    expect(plan.planned[0].upcomingId).toBe('u1');
    // the old current segment keeps its old schedule_version and is not in planned
    expect(plan.keptCurrent?.scheduleVersion).toBe(1);
    expect(plan.planned.some((s) => s.trackId === 'z')).toBe(false);
  });

  it('rebuilds from now with a bumped version when nothing is playing', () => {
    const plan = reschedulePlan({
      nowMs: 5000,
      existing: [],
      scheduleVersion: 2,
      rotation,
      upcoming: [],
      segmentCount: 2,
    });
    expect(plan.keptCurrent).toBeNull();
    expect(plan.baseMs).toBe(5000);
    expect(plan.newVersion).toBe(3);
    expect(plan.planned.map((s) => [s.trackId, s.startedAtMs, s.scheduleVersion])).toEqual([
      ['a', 5000, 3],
      ['b', 105_000, 3],
    ]);
  });

  it('starts a new window at now when the current segment was removed for takedown', () => {
    const remainingFuture: ExistingSegment[] = [
      { trackId: 'a', upcomingId: null, startedAtMs: 2000, endsAtMs: 3000, durationMs: 1000, scheduleVersion: 7 },
    ];
    const plan = reschedulePlan({
      nowMs: 1500,
      existing: remainingFuture,
      scheduleVersion: 7,
      rotation,
      upcoming: [],
      segmentCount: 2,
    });
    expect(plan.keptCurrent).toBeNull();
    expect(plan.baseMs).toBe(1500);
    expect(plan.newVersion).toBe(8);
    expect(plan.planned.map((s) => [s.trackId, s.startedAtMs, s.scheduleVersion])).toEqual([
      ['a', 1500, 8],
      ['b', 101_500, 8],
    ]);
  });
});

describe('fallback cycle', () => {
  it('starts at the current track, keeps future order and fills a full loop', () => {
    const cycle = buildFallbackCycle({
      currentTrackId: 'b',
      futureTrackIds: ['u'],
      rotationTrackIds: ['a', 'b', 'c', 'd'],
    });
    expect(cycle.slice(0, 2)).toEqual(['b', 'u']);
    expect(cycle.length).toBe(6);
    expect(cycle).toEqual(['b', 'u', 'a', 'b', 'c', 'd']);
    expect(new Set(cycle)).toEqual(new Set(['a', 'b', 'c', 'd', 'u']));
  });

  it('returns the whole rotation when no timeline is materialized', () => {
    expect(
      buildFallbackCycle({ currentTrackId: null, futureTrackIds: [], rotationTrackIds: ['a', 'b'] }),
    ).toEqual(['a', 'b']);
    expect(
      buildFallbackCycle({ currentTrackId: null, futureTrackIds: [], rotationTrackIds: [] }),
    ).toEqual([]);
  });

  it('drops taken-down current/future ids before choosing the fallback cursor', () => {
    const cycle = buildEligibleFallbackCycle({
      currentTrackId: 'taken-down-current',
      futureTrackIds: ['taken-down-future', 'b', 'c'],
      rotationTrackIds: ['a', 'taken-down-current', 'b', 'c'],
      eligibleTrackIds: new Set(['a', 'b', 'c']),
    });
    expect(cycle).not.toContain('taken-down-current');
    expect(cycle).not.toContain('taken-down-future');
    expect(cycle.slice(0, 2)).toEqual(['b', 'c']);
    expect(
      buildEligibleFallbackCycle({
        currentTrackId: 'a',
        futureTrackIds: ['b'],
        rotationTrackIds: ['a', 'b'],
        eligibleTrackIds: new Set(['a', 'b']),
      }),
    ).toEqual(
      buildFallbackCycle({ currentTrackId: 'a', futureTrackIds: ['b'], rotationTrackIds: ['a', 'b'] }),
    );
  });
});
