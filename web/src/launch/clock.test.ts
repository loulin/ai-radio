import { describe, expect, it } from 'vitest';
import {
  ServerClock,
  clampSeconds,
  computeClockOffset,
  estimateServerNow,
  roundTripMs,
  serverTimeAtResponse,
} from './clock';

describe('clock math', () => {
  it('uses the RTT/2 midpoint to compute the clock offset', () => {
    const sample = { serverTimeMs: 1_000_000, sentAtMs: 1000, receivedAtMs: 1200 };
    expect(roundTripMs(sample)).toBe(200);
    expect(computeClockOffset(sample)).toBe(998_900);
    expect(serverTimeAtResponse(sample)).toBe(1_000_100);
    expect(estimateServerNow(998_900, 1200)).toBe(1_000_100);
  });

  it('handles a zero-latency response', () => {
    const sample = { serverTimeMs: 5_000, sentAtMs: 500, receivedAtMs: 500 };
    expect(computeClockOffset(sample)).toBe(4_500);
    expect(estimateServerNow(4_500, 500)).toBe(5_000);
  });
});

describe('ServerClock', () => {
  it('estimates server epoch time from the monotonic baseline after a sample', () => {
    let perf = 1000;
    const clock = new ServerClock(() => perf);
    expect(clock.isSynced).toBe(false);
    const snapshot = clock.sample(1_000_000, 1000, 1200);
    expect(snapshot.synced).toBe(true);
    expect(snapshot.rttMs).toBe(200);
    expect(snapshot.offsetMs).toBe(998_900);

    perf = 1200;
    expect(clock.now()).toBe(1_000_100);
    perf = 5200;
    expect(clock.now()).toBe(1_004_100);
  });

  it('never moves backwards when a resync produces a lower offset', () => {
    let perf = 1000;
    const clock = new ServerClock(() => perf);
    clock.sample(1_000_000, 1000, 1200); // offset 998_900
    perf = 1500;
    expect(clock.now()).toBe(1_000_400);

    // A later sample implies an earlier server time (bad RTT sample). Clamp.
    clock.sample(1_000_000, 1500, 1500); // offset 998_500
    expect(clock.now()).toBe(1_000_400);
    expect(clock.now()).toBe(1_000_400);

    perf = 2000;
    expect(clock.now()).toBe(1_000_500);
  });

  it('resetMonotonicGuard lets a fresh timeline move time again', () => {
    let perf = 1000;
    const clock = new ServerClock(() => perf);
    clock.sample(1_000_000, 1000, 1200);
    perf = 2000;
    expect(clock.now()).toBe(1_000_900);
    clock.sample(900_000, 2000, 2000);
    expect(clock.now()).toBe(1_000_900);
    clock.resetMonotonicGuard();
    expect(clock.now()).toBe(900_000);
  });

  it('clamps seconds into the track duration', () => {
    expect(clampSeconds(-5, 100)).toBe(0);
    expect(clampSeconds(42, 100)).toBe(42);
    expect(clampSeconds(500, 100)).toBe(100);
    expect(clampSeconds(Number.NaN, 100)).toBe(0);
  });
});
