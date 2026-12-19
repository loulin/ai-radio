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
import { LaunchDbService } from './launch-db.service';
import { LaunchTimelineService } from './launch-timeline.service';
import { isValidUuid } from './guest-token';
import type { LaunchFallbackManifest } from './launch.types';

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
      'X-Internal-Token': process.env.INTERNAL_TOKEN ?? 'ai-radio-local-internal-token',
    };
    const range = req.headers.range;
    if (typeof range === 'string' && range.length > 0) headers.Range = range;

    let upstream: globalThis.Response;
    try {
      upstream = await fetch(url, {
        method: headOnly ? 'HEAD' : 'GET',
        headers,
        signal: AbortSignal.timeout(15_000),
      });
    } catch {
      throw new BadGatewayException({
        code: 'AUDIO_UPSTREAM_UNAVAILABLE',
        message: 'Audio CDN is temporarily unavailable.',
      });
    }

    if (upstream.status === 404) {
      throw new NotFoundException({ code: 'TRACK_AUDIO_NOT_FOUND', message: 'Track audio not found' });
    }
    const allowedStatuses = [200, 206, 304, 416];
    if (!allowedStatuses.includes(upstream.status)) {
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
    res.setHeader('Cache-Control', 'public, max-age=86400, immutable');
    res.status(upstream.status);

    if (headOnly || upstream.status === 304 || upstream.status === 416) {
      res.end();
      return;
    }
    const body = Buffer.from(await upstream.arrayBuffer());
    if (upstream.headers.get('content-length') === null) {
      res.setHeader('Content-Length', String(body.length));
    }
    res.end(body);
  }
}
