jest.mock('@nestjs/common', () => {
  class HttpException extends Error {
    constructor(private readonly response: unknown, private readonly code: number) {
      super('HttpException');
    }
    getStatus(): number {
      return this.code;
    }
    getResponse(): unknown {
      return this.response;
    }
  }
  class BadGatewayException extends HttpException {
    constructor(response: unknown) {
      super(response, 502);
    }
  }
  class NotFoundException extends HttpException {
    constructor(response: unknown) {
      super(response, 404);
    }
  }
  const decorator = () => () => undefined;
  return {
    BadGatewayException,
    NotFoundException,
    Controller: decorator,
    Get: decorator,
    Head: decorator,
    Header: decorator,
    Param: decorator,
    Req: decorator,
    Res: decorator,
    Injectable: decorator,
    Logger: class {
      log(): void {}
      warn(): void {}
      error(): void {}
    },
  };
});
import { Writable } from 'node:stream';
import type { Request, Response } from 'express';
import { LaunchCdnController } from './launch-cdn.controller';

const TRACK_ID = 'c4f5ff70-d658-4d99-8680-64755fc5260b';

class CaptureResponse extends Writable {
  readonly headers: Record<string, string> = {};
  readonly chunks: Buffer[] = [];
  statusCode = 0;
  setHeader(name: string, value: string | number | readonly string[]): this {
    this.headers[name.toLowerCase()] = Array.isArray(value) ? value.join(',') : String(value);
    return this;
  }
  status(code: number): this {
    this.statusCode = code;
    return this;
  }
  override _write(chunk: Buffer | string, _encoding: BufferEncoding, callback: (error?: Error | null) => void): void {
    this.chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
    callback();
  }
}

function setup() {
  const db = {
    async query() {
      return [{ id: TRACK_ID }];
    },
  };
  const controller = new LaunchCdnController(db as never, {} as never);
  return { controller };
}

describe('LaunchCdnController proxy', () => {
  afterEach(() => {
    jest.restoreAllMocks();
  });

  it('forwards conditional/range headers and streams with no-store caching', async () => {
    const { controller } = setup();
    const fetchMock = jest.spyOn(globalThis, 'fetch').mockResolvedValue(
      new Response(Buffer.from('audio-bytes'), {
        status: 206,
        headers: {
          'content-type': 'audio/mp4',
          'content-range': 'bytes 0-10/20',
          'content-length': '11',
          etag: '"v1"',
        },
      }),
    );
    const res = new CaptureResponse();
    const req = {
      headers: {
        range: 'bytes=0-10',
        'if-none-match': '"v1"',
        'if-modified-since': 'Wed, 01 Jan 2025 00:00:00 GMT',
        'if-range': '"v1"',
      },
    } as unknown as Request;

    await controller.getTrackFile(`${TRACK_ID}.m4a`, req, res as unknown as Response);

    expect(res.statusCode).toBe(206);
    expect(res.headers['cache-control']).toBe('no-store');
    expect(res.headers['content-range']).toBe('bytes 0-10/20');
    expect(Buffer.concat(res.chunks).toString()).toBe('audio-bytes');
    const [, init] = fetchMock.mock.calls[0] ?? [];
    expect(init?.headers).toMatchObject({
      range: 'bytes=0-10',
      'if-none-match': '"v1"',
      'if-modified-since': 'Wed, 01 Jan 2025 00:00:00 GMT',
      'if-range': '"v1"',
    });
  });

  it('keeps 304 responses non-cacheable and empty', async () => {
    const { controller } = setup();
    jest.spyOn(globalThis, 'fetch').mockResolvedValue(
      new Response(null, { status: 304, headers: { etag: '"v1"' } }),
    );
    const res = new CaptureResponse();
    await controller.headTrackFile(`${TRACK_ID}.m4a`, { headers: {} } as unknown as Request, res as unknown as Response);
    expect(res.statusCode).toBe(304);
    expect(res.headers['cache-control']).toBe('no-store');
    expect(res.headers.etag).toBe('"v1"');
    expect(res.chunks).toEqual([]);
  });

  it('does not abort a slow response body after the header timeout', async () => {
    jest.useFakeTimers();
    try {
      const { controller } = setup();
      const encoder = new TextEncoder();
      const body = new ReadableStream<Uint8Array>({
        start(streamController) {
          setTimeout(() => {
            streamController.enqueue(encoder.encode('late-audio'));
            streamController.close();
          }, 20_000);
        },
      });
      jest.spyOn(globalThis, 'fetch').mockResolvedValue(new Response(body, { status: 200 }));
      const res = new CaptureResponse();
      const pending = controller.getTrackFile(
        `${TRACK_ID}.m4a`,
        { headers: {} } as unknown as Request,
        res as unknown as Response,
      );
      await jest.advanceTimersByTimeAsync(20_000);
      await pending;
      expect(Buffer.concat(res.chunks).toString()).toBe('late-audio');
    } finally {
      jest.useRealTimers();
    }
  });

  it('rejects malformed file names before DB or upstream access', async () => {
    const { controller } = setup();
    const fetchMock = jest.spyOn(globalThis, 'fetch');
    await expect(
      controller.getTrackFile('..%2Fsecret.m4a', { headers: {} } as unknown as Request, new CaptureResponse() as unknown as Response),
    ).rejects.toMatchObject({ code: 404 });
    expect(fetchMock).not.toHaveBeenCalled();
  });
});
