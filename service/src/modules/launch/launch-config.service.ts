import {
  ConflictException,
  Injectable,
  Logger,
  UnprocessableEntityException,
} from '@nestjs/common';
import type { PoolClient, Queryable } from 'pg';
import { LaunchDbService, acquireLaunchLock } from './launch-db.service';
import {
  buildConfigResponse,
  mergeRuntimeConfig,
  parseStoredRuntimeConfig,
  resolveModelProvider,
  runtimeConfigsEqual,
  validateConfigUpdate,
  type LaunchConfigResponse,
  type LaunchRuntimeConfig,
  type MusicModelProvider,
} from './launch-config';

export interface EffectiveLaunchConfig {
  runtime: LaunchRuntimeConfig;
  flagsVersion: number;
  workerOnline: boolean;
  modelProvider: MusicModelProvider;
}

interface RuntimeConfigRow {
  config_json: unknown;
  flags_version: number;
}

@Injectable()
export class LaunchConfigService {
  private readonly logger = new Logger(LaunchConfigService.name);
  private readonly modelProvider: MusicModelProvider;

  constructor(private readonly db: LaunchDbService) {
    this.modelProvider = resolveModelProvider();
  }

  private async readStored(client?: Queryable): Promise<{ runtime: LaunchRuntimeConfig; flagsVersion: number }> {
    const runner = client ?? this.db.pool;
    const res = await runner.query<RuntimeConfigRow>(
      'SELECT "config_json", "flags_version" FROM launch_runtime_config WHERE "id" = 1',
    );
    if (res.rows.length === 0) {
      this.logger.warn('launch_runtime_config row missing; using safe defaults');
      return { runtime: parseStoredRuntimeConfig({}), flagsVersion: 1 };
    }
    return {
      runtime: parseStoredRuntimeConfig(res.rows[0].config_json),
      flagsVersion: Number(res.rows[0].flags_version),
    };
  }

  async isWorkerOnline(client?: Queryable): Promise<boolean> {
    const runner = client ?? this.db.pool;
    const res = await runner.query<{ online: boolean }>(
      `SELECT EXISTS (
         SELECT 1 FROM worker_metrics
         WHERE "status" IN ('online', 'busy')
           AND "last_heartbeat_at" >= now() - interval '90 seconds'
       ) AS online`,
    );
    return res.rows[0]?.online === true;
  }

  async getEffective(client?: Queryable): Promise<EffectiveLaunchConfig> {
    const { runtime, flagsVersion } = await this.readStored(client);
    const workerOnline = await this.isWorkerOnline(client);
    return { runtime, flagsVersion, workerOnline, modelProvider: this.modelProvider };
  }

  async getConfigResponse(nowMs: number = Date.now()): Promise<LaunchConfigResponse> {
    const effective = await this.getEffective();
    return buildConfigResponse({
      runtime: effective.runtime,
      flagsVersion: effective.flagsVersion,
      workerOnline: effective.workerOnline,
      modelProvider: effective.modelProvider,
      nowMs,
    });
  }

  async updateConfig(body: unknown): Promise<LaunchConfigResponse> {
    const validated = validateConfigUpdate(body);
    if (!validated.ok) {
      throw new UnprocessableEntityException({ code: validated.code, message: validated.message });
    }
    const patch = validated.value;
    const updated = await this.db.withTransaction(async (client: PoolClient) => {
      await acquireLaunchLock(client);
      const res = await client.query<RuntimeConfigRow>(
        'SELECT "config_json", "flags_version" FROM launch_runtime_config WHERE "id" = 1 FOR UPDATE',
      );
      if (res.rows.length === 0) {
        throw new Error('launch_runtime_config row missing; migration not applied');
      }
      const currentVersion = Number(res.rows[0].flags_version);
      if (patch.expected_flags_version !== undefined && patch.expected_flags_version !== currentVersion) {
        throw new ConflictException({
          code: 'FLAGS_VERSION_CONFLICT',
          message: `Expected flags_version ${patch.expected_flags_version}, but current is ${currentVersion}`,
        });
      }
      const currentRuntime = parseStoredRuntimeConfig(res.rows[0].config_json);
      const nextRuntime = mergeRuntimeConfig(currentRuntime, patch);
      nextRuntime.flags.live_song_generation.worker_online = false;
      if (runtimeConfigsEqual(currentRuntime, nextRuntime)) {
        return { runtime: currentRuntime, flagsVersion: currentVersion };
      }
      const nextVersion = currentVersion + 1;
      await client.query(
        `UPDATE launch_runtime_config
           SET "config_json" = $1::jsonb, "flags_version" = $2, "updated_at" = now()
         WHERE "id" = 1`,
        [JSON.stringify(nextRuntime), nextVersion],
      );
      return { runtime: nextRuntime, flagsVersion: nextVersion };
    });
    const workerOnline = await this.isWorkerOnline();
    return buildConfigResponse({
      runtime: updated.runtime,
      flagsVersion: updated.flagsVersion,
      workerOnline,
      modelProvider: this.modelProvider,
      nowMs: Date.now(),
    });
  }

  async isVoiceCallKilled(): Promise<boolean> {
    const res = await this.db.query<{ killed: boolean }>(
      `SELECT COALESCE((config_json #>> '{kill_switch,stop_voice_call_in}')::boolean, false) AS killed
       FROM launch_runtime_config WHERE id = 1`,
    );
    return res[0]?.killed === true;
  }

  getModelProvider(): MusicModelProvider {
    return this.modelProvider;
  }
}
