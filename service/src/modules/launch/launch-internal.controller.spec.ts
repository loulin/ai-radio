jest.mock('@nestjs/common', () => {
  type Meta = Record<string, unknown>;
  const metadata = new WeakMap<object, Meta>();
  const metaFor = (target: object): Meta => {
    let current = metadata.get(target);
    if (!current) {
      current = {};
      metadata.set(target, current);
    }
    return current;
  };
  class HttpException extends Error {
    constructor(private readonly exceptionResponse: unknown, private readonly status: number) {
      super(typeof exceptionResponse === 'string' ? exceptionResponse : 'HttpException');
    }
    getStatus(): number {
      return this.status;
    }
    getResponse(): unknown {
      return this.exceptionResponse;
    }
  }
  class BadRequestException extends HttpException {
    constructor(response: unknown) {
      super(response, 400);
    }
  }
  class NotFoundException extends HttpException {
    constructor(response: unknown) {
      super(response, 404);
    }
  }
  class UnauthorizedException extends HttpException {
    constructor(response: unknown) {
      super(response, 401);
    }
  }
  const Controller = (path: string) => (target: object) => {
    metaFor(target).controllerPath = path;
  };
  const UseGuards = (...guards: unknown[]) => (target: object) => {
    metaFor(target).guards = guards;
  };
  const route = (method: string) => (path: string) => (target: object, propertyKey: string) => {
    const meta = metaFor(target);
    const routes = (meta.routes as Record<string, Record<string, string>> | undefined) ?? {};
    routes[propertyKey] = { ...(routes[propertyKey] ?? {}), method, path };
    meta.routes = routes;
  };
  const HttpCode = (code: number) => (target: object, propertyKey: string) => {
    const meta = metaFor(target);
    const codes = (meta.httpCodes as Record<string, number> | undefined) ?? {};
    codes[propertyKey] = code;
    meta.httpCodes = codes;
  };
  const parameterDecorator = () => () => undefined;
  const Injectable = () => (target: unknown) => target;
  return {
    BadRequestException,
    Body: parameterDecorator,
    Controller,
    Get: route('GET'),
    HttpCode,
    Injectable,
    NotFoundException,
    Post: route('POST'),
    Put: route('PUT'),
    UnauthorizedException,
    UseGuards,
    __metadata: metadata,
  };
});
jest.mock('./launch-config.service', () => ({ LaunchConfigService: class {} }));
jest.mock('./launch-db.service', () => ({ LaunchDbService: class {} }));
jest.mock('./launch-timeline.service', () => ({ LaunchTimelineService: class {} }));

import { UnauthorizedException, type ExecutionContext } from '@nestjs/common';
import { InternalTokenGuard } from '../../common/internal-token.guard';
import { LaunchInternalController } from './launch-internal.controller';

function metadata(): WeakMap<object, Record<string, unknown>> {
  return (jest.requireMock('@nestjs/common') as { __metadata: WeakMap<object, Record<string, unknown>> }).__metadata;
}

function contextWithInternalToken(token?: string): ExecutionContext {
  const req = {
    header(name: string) {
      return name.toLowerCase() === 'x-internal-token' ? token : undefined;
    },
  };
  return {
    switchToHttp: () => ({ getRequest: () => req }),
  } as unknown as ExecutionContext;
}

describe('POST /internal/v1/launch/reschedule', () => {
  const originalToken = process.env.INTERNAL_TOKEN;

  afterEach(() => {
    if (originalToken === undefined) delete process.env.INTERNAL_TOKEN;
    else process.env.INTERNAL_TOKEN = originalToken;
    jest.restoreAllMocks();
  });

  it('is wired as a guarded POST route on the internal launch controller', () => {
    const controllerMeta = metadata().get(LaunchInternalController);
    expect(controllerMeta).toMatchObject({ controllerPath: 'internal/v1/launch' });
    expect(controllerMeta?.guards).toContain(InternalTokenGuard);
    const protoMeta = metadata().get(LaunchInternalController.prototype);
    expect(protoMeta?.routes).toMatchObject({ reschedule: { method: 'POST', path: 'reschedule' } });
    expect(protoMeta?.httpCodes).toMatchObject({ reschedule: 200 });
  });

  it('requires X-Internal-Token and rejects missing or wrong tokens', () => {
    process.env.INTERNAL_TOKEN = 'test-internal-token';
    const guard = new InternalTokenGuard();
    expect(guard.canActivate(contextWithInternalToken('test-internal-token'))).toBe(true);
    for (const token of [undefined, '', 'wrong-token']) {
      try {
        guard.canActivate(contextWithInternalToken(token));
        throw new Error('Expected UnauthorizedException');
      } catch (error) {
        expect(error).toBeInstanceOf(UnauthorizedException);
        const http = error as UnauthorizedException;
        expect(http.getStatus()).toBe(401);
        expect(http.getResponse()).toMatchObject({ code: 'INVALID_INTERNAL_TOKEN' });
      }
    }
  });

  it('calls LaunchTimelineService.rescheduleFuture with Date.now() and returns the response shape', async () => {
    const nowSpy = jest.spyOn(Date, 'now').mockReturnValue(1_766_000_000_000);
    const rescheduleFuture = jest.fn().mockResolvedValue({ scheduleVersion: 58 });
    const timeline = { rescheduleFuture };
    const controller = new LaunchInternalController({} as never, timeline as never, {} as never);
    await expect(controller.reschedule()).resolves.toEqual({
      schema_version: 1,
      schedule_version: 58,
      server_time_ms: 1_766_000_000_000,
    });
    expect(nowSpy).toHaveBeenCalled();
    expect(rescheduleFuture).toHaveBeenCalledTimes(1);
    expect(rescheduleFuture).toHaveBeenCalledWith(1_766_000_000_000);
  });

  it('propagates reschedule failures without returning a fabricated version', async () => {
    const timeline = { rescheduleFuture: jest.fn().mockRejectedValue(new Error('transaction failed')) };
    const controller = new LaunchInternalController({} as never, timeline as never, {} as never);
    await expect(controller.reschedule()).rejects.toThrow('transaction failed');
  });
});
