jest.mock('@nestjs/common', () => {
  class HttpException extends Error {
    constructor(private readonly exceptionResponse: unknown, private readonly status: number) {
      super('HttpException');
    }
    getStatus(): number {
      return this.status;
    }
    getResponse(): unknown {
      return this.exceptionResponse;
    }
  }
  class NotFoundException extends HttpException {
    constructor(response: unknown) {
      super(response, 404);
    }
  }
  class ForbiddenException extends HttpException {
    constructor(response: unknown) {
      super(response, 403);
    }
  }
  class UnprocessableEntityException extends HttpException {
    constructor(response: unknown) {
      super(response, 422);
    }
  }
  class ConflictException extends HttpException {
    constructor(response: unknown) {
      super(response, 409);
    }
  }
  const Injectable = () => (target: unknown) => target;
  class Logger {
    log(): void {}
    warn(): void {}
    error(): void {}
  }
  return {
    HttpException,
    NotFoundException,
    ForbiddenException,
    UnprocessableEntityException,
    ConflictException,
    Injectable,
    Logger,
  };
});
jest.mock('./launch-config.service', () => ({ LaunchConfigService: class {} }));
jest.mock('./launch-db.service', () => ({ LaunchDbService: class {}, acquireLaunchLock: async () => undefined }));
jest.mock('./launch-usage.service', () => ({ LaunchUsageService: class {} }));
jest.mock('./launch-timeline.service', () => ({ LaunchTimelineService: class {} }));
jest.mock('./guest-auth.service', () => ({ GuestAuthService: class {} }));
jest.mock('../director/radio-director.service', () => ({ RadioDirectorService: class {} }));
import type { Request } from 'express';
import type { PoolClient } from 'pg';
import { LaunchRequestService } from './launch-request.service';

const TRACK_ID = 'c4f5ff70-d658-4d99-8680-64755fc5260b';
const REQUEST_ID = '11111111-1111-4111-8111-111111111111';

function setup(options: { trackExists?: boolean; requestExists?: boolean; usageAllowed?: boolean } = {}) {
  const inserted: unknown[][] = [];
  const client = {
    async query(text: string, params: unknown[]) {
      if (text.includes('FROM tracks WHERE')) return { rows: options.trackExists === false ? [] : [{ id: params[0] }] };
      if (text.includes('FROM launch_requests WHERE')) return { rows: options.requestExists === false ? [] : [{ id: params[0] }] };
      if (text.startsWith('INSERT INTO launch_reports')) {
        inserted.push(params);
        return { rows: [{ id: 'report-1', created_at: '2026-12-19T00:00:00.000Z' }] };
      }
      throw new Error('Unexpected query: ' + text);
    },
  };
  const usage = {
    calls: [] as string[],
    clients: [] as unknown[],
    async consume(scope: string, _subject: string, _limit: number, _nowMs: number, c?: PoolClient) {
      this.calls.push(scope);
      this.clients.push(c);
      return { allowed: options.usageAllowed ?? true };
    },
  };
  const db = {
    client,
    async withTransaction<T>(fn: (c: PoolClient) => Promise<T>): Promise<T> {
      return fn(client as unknown as PoolClient);
    },
  };
  const auth = {
    optionalGuest() {
      return { tokenId: null };
    },
    async hashIpForScope() {
      return 'ip-hash';
    },
  };
  const service = new LaunchRequestService(
    db as never,
    {} as never,
    usage as never,
    {} as never,
    auth as never,
    {} as never,
  );
  return { service, inserted, usage, client };
}

const req = {} as Request;

async function expectHttpError(promise: Promise<unknown>, status: number, code: string): Promise<void> {
  try {
    await promise;
    throw new Error('Expected an HTTP exception');
  } catch (error) {
    const http = error as Error & { getStatus?: () => number; getResponse?: () => unknown };
    if (typeof http.getStatus !== 'function' || typeof http.getResponse !== 'function') throw error;
    expect(http.getStatus()).toBe(status);
    expect(http.getResponse()).toMatchObject({ code });
  }
}

describe('LaunchRequestService reports', () => {
  it('requires and validates an existing target before consuming quota', async () => {
    const missing = setup({ trackExists: false });
    await expectHttpError(missing.service.createReport(req, { reason: 'other' }), 422, 'INVALID_REPORT');
    await expectHttpError(
      missing.service.createReport(req, { reason: 'other', track_id: TRACK_ID }),
      404,
      'REPORT_TARGET_NOT_FOUND',
    );
    expect(missing.usage.calls).toEqual([]);
    expect(missing.inserted).toEqual([]);
  });

  it('pairs the report insert and IP counter in the same transaction client', async () => {
    const ok = setup({ requestExists: true });
    await expect(
      ok.service.createReport(req, { reason: 'copyright', request_id: REQUEST_ID }),
    ).resolves.toEqual({ id: 'report-1', status: 'received', created_at: '2026-12-19T00:00:00.000Z' });
    expect(ok.usage.calls).toEqual(['report_ip']);
    expect(ok.usage.clients[0]).toBe(ok.client);
    expect(ok.inserted).toHaveLength(1);
  });

  it('does not insert a report when the report quota is exhausted', async () => {
    const denied = setup({ usageAllowed: false });
    await expectHttpError(
      denied.service.createReport(req, { reason: 'other', track_id: TRACK_ID }),
      429,
      'REPORT_RATE_LIMITED',
    );
    expect(denied.inserted).toEqual([]);
  });
});
