import {
  BadRequestException,
  Body,
  Controller,
  Delete,
  Get,
  Headers,
  Param,
  Patch,
  Post,
  Query,
} from '@nestjs/common';
import { IsBoolean, IsIn, IsInt, IsOptional, IsString, Max, Min } from 'class-validator';
import { RadioDirectorService } from '../director/radio-director.service';
import { TrackCatalogService } from '../catalog/track-catalog.service';
import { EntityManager } from '@mikro-orm/postgresql';
import { RoomEntity } from '../station/infrastructure/entities/room.entity';

class CreateRequestBody {
  @IsString()
  prompt!: string;

  @IsOptional()
  @IsString()
  lyrics?: string;

  @IsOptional()
  @IsString()
  vocal_style?: string;

  @IsOptional()
  @IsString()
  language?: string;

  @IsOptional()
  @IsInt()
  @Min(15)
  @Max(300)
  target_duration_sec?: number;

  @IsOptional()
  @IsIn(['wait', 'old_first'])
  wait_policy?: 'wait' | 'old_first';
}

class UpdateWaitPolicyBody {
  @IsIn(['wait', 'old_first'])
  wait_policy!: 'wait' | 'old_first';

  @IsOptional()
  @IsString()
  fallback_track_id?: string;
}

class PlayCachedBody {
  @IsOptional()
  @IsString()
  track_id?: string;

  @IsOptional()
  @IsString()
  query?: string;
}

class PinTrackBody {
  @IsBoolean()
  is_pinned!: boolean;
}

function requireSessionId(header?: string): string {
  const cleaned = (header ?? '').trim();
  if (!cleaned) {
    throw new BadRequestException({
      code: 'MISSING_SESSION_ID',
      message: 'X-Client-Session-Id header is required',
    });
  }
  return cleaned;
}

@Controller('api/v1/rooms/:roomSlug')
export class RadioPublicController {
  constructor(
    private readonly director: RadioDirectorService,
    private readonly catalog: TrackCatalogService,
    private readonly em: EntityManager,
  ) {}

  @Get('state')
  getState(@Param('roomSlug') roomSlug: string) {
    return this.director.getRoomSnapshotBySlug(roomSlug);
  }

  @Post('requests')
  createRequest(
    @Param('roomSlug') roomSlug: string,
    @Headers('x-client-session-id') sessionHeader: string | undefined,
    @Headers('idempotency-key') idempotencyKey: string | undefined,
    @Body() body: CreateRequestBody,
  ) {
    const sessionId = requireSessionId(sessionHeader);
    return this.director.submitSongRequest({
      roomSlug,
      sessionId,
      sourceType: 'text',
      prompt: body.prompt,
      lyrics: body.lyrics,
      vocalStyle: body.vocal_style,
      language: body.language,
      targetDurationSec: body.target_duration_sec,
      waitPolicy: body.wait_policy,
      idempotencyKey,
    });
  }

  @Patch('requests/:requestId/wait-policy')
  updateWaitPolicy(
    @Param('roomSlug') roomSlug: string,
    @Param('requestId') requestId: string,
    @Headers('x-client-session-id') sessionHeader: string | undefined,
    @Body() body: UpdateWaitPolicyBody,
  ) {
    const sessionId = requireSessionId(sessionHeader);
    return this.director.setWaitPolicy({
      roomSlug,
      requestId,
      sessionId,
      policy: body.wait_policy,
      fallbackTrackId: body.fallback_track_id,
    });
  }

  @Delete('requests/:requestId')
  async cancelRequest(
    @Param('roomSlug') roomSlug: string,
    @Param('requestId') requestId: string,
    @Headers('x-client-session-id') sessionHeader: string | undefined,
  ) {
    const sessionId = requireSessionId(sessionHeader);
    await this.director.cancelQueuedRequest(roomSlug, requestId, sessionId);
    return { ok: true };
  }

  @Get('tracks')
  async listTracks(
    @Param('roomSlug') roomSlug: string,
    @Query('q') q?: string,
    @Query('audio_status') audioStatus?: 'available' | 'evicted',
    @Query('pinned') pinned?: string,
    @Query('limit') limit?: string,
    @Query('offset') offset?: string,
  ) {
    const room = await this.em.findOneOrFail(RoomEntity, { slug: roomSlug });
    return this.catalog.listTracks({
      stationId: room.station.id,
      q,
      audioStatus,
      pinned: pinned === 'true' ? true : pinned === 'false' ? false : undefined,
      limit: limit ? Number(limit) : undefined,
      offset: offset ? Number(offset) : undefined,
    });
  }

  @Post('play-cached')
  playCached(
    @Param('roomSlug') roomSlug: string,
    @Headers('x-client-session-id') sessionHeader: string | undefined,
    @Body() body: PlayCachedBody,
  ) {
    const sessionId = requireSessionId(sessionHeader);
    return this.director.playCachedTrack({
      roomSlug,
      sessionId,
      trackId: body.track_id,
      query: body.query,
    });
  }

  @Post('tracks/:trackId/regenerate')
  regenerateTrack(
    @Param('roomSlug') roomSlug: string,
    @Param('trackId') trackId: string,
    @Headers('x-client-session-id') sessionHeader: string | undefined,
  ) {
    const sessionId = requireSessionId(sessionHeader);
    return this.director.regenerateEvictedTrack(roomSlug, trackId, sessionId);
  }

  @Patch('tracks/:trackId/pin')
  async pinTrack(
    @Param('roomSlug') roomSlug: string,
    @Param('trackId') trackId: string,
    @Body() body: PinTrackBody,
  ) {
    const room = await this.em.findOneOrFail(RoomEntity, { slug: roomSlug });
    return this.catalog.setTrackPinned(room.station.id, trackId, body.is_pinned);
  }

  @Post('playback/skip')
  skip(@Param('roomSlug') roomSlug: string) {
    return this.director.skipTrack(roomSlug);
  }

  @Post('playback/pause')
  pause(@Param('roomSlug') roomSlug: string) {
    return this.director.pausePlayback(roomSlug);
  }

  @Post('playback/resume')
  resume(@Param('roomSlug') roomSlug: string) {
    return this.director.resumePlayback(roomSlug);
  }

  @Post('mic/acquire')
  acquireMic(
    @Param('roomSlug') roomSlug: string,
    @Headers('x-client-session-id') sessionHeader: string | undefined,
  ) {
    const sessionId = requireSessionId(sessionHeader);
    return this.director.acquireMicLease(roomSlug, sessionId);
  }

  @Post('mic/release')
  async releaseMic(
    @Param('roomSlug') roomSlug: string,
    @Headers('x-client-session-id') sessionHeader: string | undefined,
  ) {
    const sessionId = requireSessionId(sessionHeader);
    await this.director.releaseMicLease(roomSlug, sessionId);
    return { ok: true };
  }
}
