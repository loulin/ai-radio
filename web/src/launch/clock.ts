/* Server clock: RTT/2-corrected offset on top of a monotonic performance.now() baseline. */

export interface ClockSample {
  serverTimeMs: number;
  sentAtMs: number;
  receivedAtMs: number;
}

export interface ClockSnapshot {
  synced: boolean;
  offsetMs: number;
  rttMs: number | null;
  lastServerTimeMs: number | null;
}

export function roundTripMs(sample: ClockSample): number {
  return Math.max(0, sample.receivedAtMs - sample.sentAtMs);
}

/**
 * offset = server_time - (t0+t1)/2, i.e. serverTime + rtt/2 at response receipt.
 * Adding the monotonic now() to this offset estimates the server clock.
 */
export function computeClockOffset(sample: ClockSample): number {
  return sample.serverTimeMs - (sample.sentAtMs + sample.receivedAtMs) / 2;
}

export function serverTimeAtResponse(sample: ClockSample): number {
  return Math.round(sample.serverTimeMs + roundTripMs(sample) / 2);
}

export function estimateServerNow(offsetMs: number, perfNowMs: number): number {
  return Math.round(offsetMs + perfNowMs);
}

/** Monotonic server clock. Never jumps backwards after a sync. */
export class ServerClock {
  private readonly perfNow: () => number;
  private offsetMs: number;
  private synced = false;
  private rttMs: number | null = null;
  private lastServerTimeMs: number | null = null;
  private lastEstimate: number | null = null;

  constructor(perfNow: () => number = () => performance.now()) {
    this.perfNow = perfNow;
    // Unsynced baseline: local wall clock mapped onto the monotonic timeline.
    this.offsetMs = Date.now() - perfNow();
  }

  get isSynced(): boolean {
    return this.synced;
  }

  get currentOffsetMs(): number {
    return this.offsetMs;
  }

  /** Apply a fresh now response; serverTimeMs must be the value generated server-side. */
  sample(serverTimeMs: number, sentAtMs: number, receivedAtMs: number): ClockSnapshot {
    const sample: ClockSample = { serverTimeMs, sentAtMs, receivedAtMs };
    this.offsetMs = computeClockOffset(sample);
    this.rttMs = roundTripMs(sample);
    this.lastServerTimeMs = serverTimeMs;
    this.synced = true;
    return this.snapshot();
  }

  /** Monotonic extended server time in epoch milliseconds. */
  now(): number {
    const estimate = Math.round(this.offsetMs + this.perfNow());
    if (this.lastEstimate !== null && estimate < this.lastEstimate) {
      return this.lastEstimate;
    }
    this.lastEstimate = estimate;
    return estimate;
  }

  /** Reset the monotonic guard when deliberately resynchronising (e.g. a new timeline). */
  resetMonotonicGuard(): void {
    this.lastEstimate = null;
  }

  snapshot(): ClockSnapshot {
    return { synced: this.synced, offsetMs: this.offsetMs, rttMs: this.rttMs, lastServerTimeMs: this.lastServerTimeMs };
  }
}

/** True when the estimated server time is at or past the given boundary. */
export function hasPassed(serverNowMs: number, boundaryMs: number, toleranceMs = 0): boolean {
  return serverNowMs >= boundaryMs - toleranceMs;
}

/** Clamp a position to [0, duration]. */
export function clampSeconds(value: number, durationSec: number): number {
  if (!Number.isFinite(value)) return 0;
  if (!Number.isFinite(durationSec) || durationSec <= 0) return 0;
  return Math.max(0, Math.min(durationSec, value));
}
