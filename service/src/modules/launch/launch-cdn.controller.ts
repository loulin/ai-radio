import {
  BadGatewayException,
  Controller,
  Get,
  Head,
  Header,
  NotFoundException,
  Param,
  Req,
  Res,
} from '@nestjs/common';
import type { Request, Response } from 'express';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { LaunchDbService } from './launch-db.service';
import { LaunchTimelineService } from './launch-timeline.service';
import { isValidUuid } from './guest-token';
import type { LaunchFallbackManifest } from './launch.types';
import { resolveInternalToken } from '../../common/runtime-secrets';

const TRACK_FILE_RE = /^([0-9a-fA-F-]{36})\.(m4a|opus)$/;

@Controller()
export class LaunchCdnController {
  constructor(
    private readonly db: LaunchDbService,
    private readonly timeline: LaunchTimelineService,
  ) {}

  @Get('manifests/fallback.json')
  @Header('Cache-Control', 'no-store')
  getFallbackManifest(): Promise<LaunchFallbackManifest> {
    return this.timeline.getFallbackManifest();
  }

  @Get('tracks/:file')
  async getTrackFile(
    @Param('file') file: string,
    @Req() req: Request,
    @Res() res: Response,
  ): Promise<void> {
    await this.proxyTrack(file, req, res, false);
  }

  @Head('tracks/:file')
  async headTrackFile(
    @Param('file') file: string,
    @Req() req: Request,
    @Res() res: Response,
  ): Promise<void> {
    await this.proxyTrack(file, req, res, true);
  }

  private async proxyTrack(
    file: string,
    req: Request,
    res: Response,
    headOnly: boolean,
  ): Promise<void> {
    // Tracks are retractable. Do not let browsers or shared caches keep serving
    // bytes (or error responses) after a takedown; every request hits this origin.
    res.setHeader('Cache-Control', 'no-store');
    const match = TRACK_FILE_RE.exec(file);
    if (!match || !isValidUuid(match[1])) {
      throw new NotFoundException({ code: 'TRACK_AUDIO_NOT_FOUND', message: 'Track audio not found' });
    }
    const trackId = match[1];
    const extension = match[2];
    const eligible = await this.db.query<{ id: string }>(
      `SELECT t."id" FROM tracks t
       LEFT JOIN launch_track_takedowns k ON k."track_id" = t."id"
       WHERE t."id" = $1 AND t."audio_status" = 'available' AND k."track_id" IS NULL`,
      [trackId],
    );
    if (eligible.length === 0) {
      throw new NotFoundException({ code: 'TRACK_AUDIO_NOT_FOUND', message: 'Track audio not found' });
    }

    const host = process.env.MEDIA_WORKER_HOST ?? '127.0.0.1';
    const port = process.env.MEDIA_WORKER_PORT ?? '3310';
    const url = `http://${host}:${port}/media/v1/cdn/tracks/${trackId}.${extension}`;
    const headers: Record<string, string> = {
      'X-Internal-Token': resolveInternalToken(),
    };
    for (const name of ['range', 'if-none-match', 'if-modified-since', 'if-range'] as const) {
      const value = req.headers[name];
      if (typeof value === 'string' && value.length > 0) headers[name] = value;
      else if (Array.isArray(value) && value.length > 0) headers[name] = value.join(', ');
    }

    let upstream: globalThis.Response;
    const abortController = new AbortController();
    const responseHeaderTimeout = setTimeout(() => {
      abortController.abort();
    }, 15_000);
    try {
      upstream = await fetch(url, {
        method: headOnly ? 'HEAD' : 'GET',
        headers,
        signal: abortController.signal,
      });
    } catch {
      throw new BadGatewayException({
        code: 'AUDIO_UPSTREAM_UNAVAILABLE',
        message: 'Audio CDN is temporarily unavailable.',
      });
    } finally {
      // This timeout covers connection/response headers only. Once headers are
      // received the stream may legitimately take minutes on a slow connection.
      clearTimeout(responseHeaderTimeout);
    }

    if (upstream.status === 404) {
      throw new NotFoundException({ code: 'TRACK_AUDIO_NOT_FOUND', message: 'Track audio not found' });
    }
    const allowedStatuses = [200, 206, 304, 416];
    if (!allowedStatuses.includes(upstream.status)) {
      await upstream.body?.cancel().catch(() => undefined);
      throw new BadGatewayException({
        code: 'AUDIO_UPSTREAM_ERROR',
        message: `Audio CDN returned an unexpected status (${upstream.status}).`,
      });
    }

    const forward = ['content-type', 'content-length', 'content-range', 'accept-ranges', 'etag', 'last-modified'];
    for (const name of forward) {
      const value = upstream.headers.get(name);
      if (value !== null) res.setHeader(name, value);
    }
    res.status(upstream.status);

    if (headOnly || upstream.status === 304 || upstream.status === 416) {
      await upstream.body?.cancel().catch(() => undefined);
      res.end();
      return;
    }
    if (!upstream.body) {
      res.end();
      return;
    }
    try {
      await pipeline(
        Readable.fromWeb(upstream.body as import('node:stream/web').ReadableStream),
        res,
      );
    } catch (err) {
      if (!res.writableEnded) res.destroy(err instanceof Error ? err : undefined);
    }
  }
}
