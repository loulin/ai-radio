import { Injectable } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { LaunchDbService } from './launch-db.service';
import { utcDayKey } from './guest-token';

export interface CounterConsumeResult {
  allowed: boolean;
  count: number;
}

@Injectable()
export class LaunchUsageService {
  constructor(private readonly db: LaunchDbService) {}

  /** Atomic conditional increment; never exceeds limit. */
  async consume(
    scope: string,
    subject: string,
    limit: number,
    nowMs: number = Date.now(),
    client?: PoolClient,
  ): Promise<CounterConsumeResult> {
    const day = utcDayKey(nowMs);
    const safeLimit = Math.max(0, Math.floor(limit));
    const runner = client ?? this.db.pool;
    if (safeLimit <= 0) {
      const cur = await runner.query<{ count: number }>(
        `SELECT "count" FROM launch_usage_counters WHERE "day" = $1::date AND "scope" = $2 AND "subject" = $3`,
        [day, scope, subject],
      );
      return { allowed: false, count: cur.rows.length > 0 ? Number(cur.rows[0].count) : 0 };
    }
    const inserted = await runner.query<{ count: number }>(
      `INSERT INTO launch_usage_counters ("day", "scope", "subject", "count", "updated_at")
       VALUES ($1::date, $2, $3, 1, now())
       ON CONFLICT ("day", "scope", "subject") DO UPDATE
         SET "count" = launch_usage_counters."count" + 1, "updated_at" = now()
         WHERE launch_usage_counters."count" < $4
       RETURNING "count"`,
      [day, scope, subject, safeLimit],
    );
    if (inserted.rows.length > 0) {
      return { allowed: true, count: Number(inserted.rows[0].count) };
    }
    const current = await runner.query<{ count: number }>(
      `SELECT "count" FROM launch_usage_counters WHERE "day" = $1::date AND "scope" = $2 AND "subject" = $3`,
      [day, scope, subject],
    );
    return { allowed: false, count: current.rows.length > 0 ? Number(current.rows[0].count) : safeLimit };
  }

  /** Compensation for a failed reservation; clamps at zero. */
  async release(
    scope: string,
    subject: string,
    nowMs: number = Date.now(),
    client?: PoolClient,
  ): Promise<void> {
    const day = utcDayKey(nowMs);
    const runner = client ?? this.db.pool;
    await runner.query(
      `UPDATE launch_usage_counters
         SET "count" = GREATEST("count" - 1, 0), "updated_at" = now()
       WHERE "day" = $1::date AND "scope" = $2 AND "subject" = $3`,
      [day, scope, subject],
    );
  }
}
