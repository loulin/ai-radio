import { Injectable, Logger, OnApplicationShutdown } from '@nestjs/common';
import { Pool, type PoolClient, type Queryable } from 'pg';

export const LAUNCH_ADVISORY_LOCK_KEY = 84120001;

export async function acquireLaunchLock(client: Queryable): Promise<void> {
  await client.query('SELECT pg_advisory_xact_lock($1)', [LAUNCH_ADVISORY_LOCK_KEY]);
}

/**
 * Dedicated raw-SQL PostgreSQL pool for the launch control plane. Raw SQL keeps
 * the transactional guarantees (conditional counter upserts, advisory locks,
 * timeline segment replacement) explicit and independent from ORM identity maps.
 */
@Injectable()
export class LaunchDbService implements OnApplicationShutdown {
  private readonly logger = new Logger(LaunchDbService.name);
  readonly pool: Pool;

  constructor() {
    this.pool = new Pool({
      host: process.env.POSTGRES_HOST ?? '127.0.0.1',
      port: Number(process.env.POSTGRES_PORT ?? 5432),
      user: process.env.POSTGRES_USER ?? 'postgres',
      password: process.env.POSTGRES_PASSWORD ?? 'postgres',
      database: process.env.POSTGRES_DB ?? 'ai_radio',
      max: Number(process.env.LAUNCH_DB_POOL_MAX ?? 10),
    });
    this.pool.on('error', (err: unknown) => {
      this.logger.error(`Launch DB pool error: ${err instanceof Error ? err.message : String(err)}`);
    });
  }

  async query<R = Record<string, unknown>>(
    text: string,
    params: unknown[] = [],
  ): Promise<R[]> {
    const result = await this.pool.query<R>(text, params);
    return result.rows;
  }

  async withTransaction<T>(fn: (client: PoolClient) => Promise<T>): Promise<T> {
    const client = await this.pool.connect();
    try {
      await client.query('BEGIN');
      const result = await fn(client);
      await client.query('COMMIT');
      return result;
    } catch (err) {
      try {
        await client.query('ROLLBACK');
      } catch (rollbackErr) {
        this.logger.error(`Launch DB rollback failed: ${rollbackErr instanceof Error ? rollbackErr.message : String(rollbackErr)}`);
      }
      throw err;
    } finally {
      client.release();
    }
  }

  /** Consistent read-only snapshot for responses that aggregate several SELECTs. */
  async withReadSnapshot<T>(fn: (client: PoolClient) => Promise<T>): Promise<T> {
    const client = await this.pool.connect();
    try {
      await client.query('BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY');
      const result = await fn(client);
      await client.query('COMMIT');
      return result;
    } catch (err) {
      try {
        await client.query('ROLLBACK');
      } catch (rollbackErr) {
        this.logger.error(`Launch DB rollback failed: ${rollbackErr instanceof Error ? rollbackErr.message : String(rollbackErr)}`);
      }
      throw err;
    } finally {
      client.release();
    }
  }

  async onApplicationShutdown(): Promise<void> {
    await this.pool.end();
  }
}
