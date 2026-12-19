import {
  BadRequestException,
  Body,
  Controller,
  Get,
  HttpCode,
  NotFoundException,
  Post,
  Put,
  UseGuards,
} from '@nestjs/common';
import { InternalTokenGuard } from '../../common/internal-token.guard';
import { LaunchConfigService } from './launch-config.service';
import { LaunchDbService } from './launch-db.service';
import { LaunchTimelineService } from './launch-timeline.service';
import { isValidUuid, utcDayKey } from './guest-token';

function isPlainRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

@Controller('internal/v1/launch')
@UseGuards(InternalTokenGuard)
export class LaunchInternalController {
  constructor(
    private readonly config: LaunchConfigService,
    private readonly timeline: LaunchTimelineService,
    private readonly db: LaunchDbService,
  ) {}

  @Put('flags')
  @HttpCode(200)
  updateFlags(@Body() body: unknown) {
    return this.config.updateConfig(body);
  }

  @Post('reschedule')
  @HttpCode(200)
  async reschedule() {
    const nowMs = Date.now();
    const result = await this.timeline.rescheduleFuture(nowMs);
    return {
      schema_version: 1 as const,
      schedule_version: result.scheduleVersion,
      server_time_ms: Date.now(),
    };
  }

  @Post('takedown')
  @HttpCode(200)
  async takedown(@Body() body: unknown) {
    if (!isPlainRecord(body)) {
      throw new BadRequestException({ code: 'INVALID_REQUEST', message: 'Request body must be a JSON object' });
    }
    if (!isValidUuid(body.track_id)) {
      throw new BadRequestException({ code: 'INVALID_TRACK_ID', message: 'track_id must be a valid UUID' });
    }
    if (body.action !== 'take_down' && body.action !== 'restore') {
      throw new BadRequestException({
        code: 'INVALID_ACTION',
        message: "action must be 'take_down' or 'restore'",
      });
    }
    let reason: string | null = null;
    if (body.reason !== undefined && body.reason !== null) {
      if (typeof body.reason !== 'string' || [...body.reason].length > 500) {
        throw new BadRequestException({ code: 'INVALID_REASON', message: 'reason must be a string of at most 500 characters' });
      }
      reason = body.reason.trim() || null;
    }
    const result = await this.timeline.takeDown({
      trackId: body.track_id,
      action: body.action,
      reason,
    });
    return {
      schema_version: 1,
      track_id: result.trackId,
      action: result.action,
      taken_down: result.takenDown,
      schedule_version: result.scheduleVersion,
      server_time_ms: Date.now(),
    };
  }

  @Get('status')
  async status() {
    const nowMs = Date.now();
    const effective = await this.config.getEffective();
    const snapshot = await this.timeline.getStatusSnapshot(nowMs);
    const usageRows = await this.db.query<{ scope: string; total: number }>(
      `SELECT "scope", COALESCE(sum("count"), 0)::int AS total
       FROM launch_usage_counters
       WHERE "day" = $1::date
       GROUP BY "scope"`,
      [utcDayKey(nowMs)],
    );
    const usageToday: Record<string, number> = {};
    for (const row of usageRows) usageToday[row.scope] = Number(row.total);

    const queueRes = await this.db.query<{ count: number }>(
      `SELECT count(*)::int AS count FROM song_requests
       WHERE "requester_session_id" LIKE 'guest:%' AND "status" IN ('queued', 'generating')`,
    );
    const activeRes = await this.db.query<{ count: number }>(
      `SELECT count(*)::int AS count FROM song_requests
       WHERE "requester_session_id" LIKE 'guest:%' AND "status" = 'generating'`,
    );
    const upcomingRes = await this.db.query<{ count: number }>(
      'SELECT count(*)::int AS count FROM launch_upcoming',
    );
    const upcomingTracks = await this.db.query<{ track_id: string; title: string; source: string; request_id: string | null }>(
      `SELECT u."track_id", t."title", u."source", u."request_id"
       FROM launch_upcoming u JOIN tracks t ON t.id = u."track_id"
       ORDER BY u."created_at" ASC, u."id" ASC LIMIT 10`,
    );
    const flags = {
      ...effective.runtime.flags,
      live_song_generation: {
        ...effective.runtime.flags.live_song_generation,
        worker_online: effective.workerOnline,
      },
    };
    return {
      schema_version: 1,
      server_time_ms: nowMs,
      model_provider: effective.modelProvider,
      flags_version: effective.flagsVersion,
      worker_online: effective.workerOnline,
      maintenance: effective.runtime.maintenance,
      release: effective.runtime.release,
      kill_switch: effective.runtime.kill_switch,
      flags,
      schedule_version: snapshot.scheduleVersion,
      queue_depth: Number(queueRes[0]?.count ?? 0),
      active_generation_count: Number(activeRes[0]?.count ?? 0),
      max_queue_depth: effective.runtime.flags.live_song_generation.max_queue_depth,
      upcoming_count: Number(upcomingRes[0]?.count ?? 0),
      upcoming: upcomingTracks,
      usage_today: usageToday,
      recent_segments: snapshot.recentSegments,
    };
  }
}
