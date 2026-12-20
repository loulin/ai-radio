jest.mock('@nestjs/common', () => {
  class HttpException extends Error {
    constructor(private readonly response: unknown, private readonly status: number) {
      super('HttpException');
    }
    getStatus(): number {
      return this.status;
    }
    getResponse(): unknown {
      return this.response;
    }
  }
  class ConflictException extends HttpException {
    constructor(response: unknown) {
      super(response, 409);
    }
  }
  class UnprocessableEntityException extends HttpException {
    constructor(response: unknown) {
      super(response, 422);
    }
  }
  const decorator = () => () => undefined;
  class Logger {
    log(): void {}
    warn(): void {}
    error(): void {}
  }
  return {
    ConflictException,
    Injectable: decorator,
    Logger,
    UnprocessableEntityException,
  };
});
jest.mock('./launch-db.service', () => ({
  LaunchDbService: class {},
  acquireLaunchLock: async () => undefined,
}));
import { createDefaultRuntimeConfig, type LaunchRuntimeConfig } from './launch-config';
import { LaunchConfigService } from './launch-config.service';

function setup(initialStored: unknown = createDefaultRuntimeConfig()) {
  let storedRuntime: unknown = initialStored;
  let version = 3;
  const updates: unknown[][] = [];
  const client = {
    async query(text: string, params: unknown[] = []) {
      if (text.includes('FOR UPDATE') || text.includes('FROM launch_runtime_config WHERE "id" = 1')) {
        return { rows: [{ config_json: storedRuntime, flags_version: version }] };
      }
      if (text.startsWith('UPDATE launch_runtime_config')) {
        updates.push(params);
        storedRuntime = JSON.parse(String(params[0])) as LaunchRuntimeConfig;
        version = Number(params[1]);
        return { rows: [] };
      }
      throw new Error('Unexpected query: ' + text);
    },
  };
  const db = {
    pool: {
      async query(text: string) {
        if (text.includes('worker_metrics')) return { rows: [{ online: false }] };
        return { rows: [{ config_json: storedRuntime, flags_version: version }] };
      },
    },
    async withTransaction<T>(fn: (c: typeof client) => Promise<T>): Promise<T> {
      return fn(client);
    },
  };
  return { service: new LaunchConfigService(db as never), updates, getVersion: () => version };
}

describe('LaunchConfigService update versioning', () => {
  it('returns the current version without a write for a no-op patch', async () => {
    const { service, updates, getVersion } = setup();
    const result = await service.updateConfig({
      flags: { radio_playback: { enabled: true } },
      expected_flags_version: 3,
    });
    expect(result.flags_version).toBe(3);
    expect(getVersion()).toBe(3);
    expect(updates).toHaveLength(0);
  });

  it('increments and stores the runtime config for an actual change', async () => {
    const { service, updates, getVersion } = setup();
    const result = await service.updateConfig({ maintenance: { enabled: true, message: 'Bridge check' } });
    expect(result.flags_version).toBe(4);
    expect(result.maintenance).toEqual({ enabled: true, message: 'Bridge check' });
    expect(getVersion()).toBe(4);
    expect(updates).toHaveLength(1);
  });

  it('drops the retired text-request quota from legacy DB config in GET /v1/config output', async () => {
    const legacyStored = {
      flags: {
        radio_playback: { enabled: true },
        text_song_request: {
          enabled: true,
          mode: 'library_match',
          max_per_token_per_day: 5,
        },
      },
      maintenance: { enabled: false, message: '' },
    };
    const { service } = setup(legacyStored);
    const response = await service.getConfigResponse(1_000);
    expect(response.flags.text_song_request).toEqual({ enabled: true, mode: 'library_match' });
    expect(Object.prototype.hasOwnProperty.call(response.flags.text_song_request, 'max_per_token_per_day')).toBe(false);
    expect(response.flags.radio_playback.enabled).toBe(true);
  });
});
