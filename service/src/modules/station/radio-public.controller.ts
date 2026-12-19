import {
  BadRequestException,
  Body,
  Controller,
  Delete,
  Get,
  Headers,
  NotFoundException,
  Param,
  Patch,
  Post,
  Query,
  Res,
  StreamableFile,
  UseGuards,
} from '@nestjs/common';
import type { Response } from 'express';
import { IsBoolean, IsIn, IsInt, IsNumber, IsOptional, IsString, Max, MaxLength, Min } from 'class-validator';
import {
  AMBIENT_SOUND_PRESETS,
  PERSONA_PRESETS,
  type AmbientSoundPreset,
  type PersonaPreset,
} from '../../common/domain.types';
import { RadioDirectorService } from '../director/radio-director.service';
import { TrackCatalogService } from '../catalog/track-catalog.service';
import { EntityManager } from '@mikro-orm/postgresql';
import { RoomEntity } from '../station/infrastructure/entities/room.entity';
import { TrackEntity } from '../catalog/infrastructure/entities/track.entity';
import { MediaWorkerClient } from '../director/infrastructure/media-worker.client';
import type { RequestLyricsMode } from '../queue/infrastructure/entities/song-request.entity';
import { LegacyRoomWriteGuard } from '../launch/legacy-room-write.guard';

class CreateRequestBody {
  @IsString()
  prompt!: string;

  @IsOptional()
  @IsString()
  @MaxLength(160)
  title?: string;

  @IsOptional()
  @IsString()
  lyrics?: string;

  @IsOptional()
  @IsIn(['default', 'generate', 'none'])
  lyrics_mode?: RequestLyricsMode;

  @IsOptional()
  @IsInt()
  @Min(40)
  @Max(220)
  bpm?: number;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  musical_key?: string;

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

class CreatePrivateRoomBody {
  @IsOptional()
  @IsString()
  client_session_id?: string;

  @IsOptional()
  @IsString()
  name?: string;

  @IsOptional()
  @IsString()
  station_slug?: string;

  @IsOptional()
  @IsIn([...PERSONA_PRESETS])
  persona_preset?: PersonaPreset;

  @IsOptional()
  @IsString()
  dj_voice?: string;
}

class UpdateRoomSettingsBody {
  @IsOptional()
  @IsNumber()
  @Min(0)
  @Max(1)
  music_volume?: number;

  @IsOptional()
  @IsNumber()
  @Min(0)
  @Max(1)
  dj_volume?: number;

  @IsOptional()
  @IsNumber()
  @Min(-30)
  @Max(0)
  ducking_db?: number;

  @IsOptional()
  @IsIn([...AMBIENT_SOUND_PRESETS])
  ambient_sound?: AmbientSoundPreset;

  @IsOptional()
  @IsNumber()
  @Min(0)
  @Max(1)
  ambient_volume?: number;

  @IsOptional()
  @IsString()
  dj_voice?: string | null;

  @IsOptional()
  @IsIn([...PERSONA_PRESETS])
  persona_preset?: PersonaPreset;

  @IsOptional()
  @IsString()
  sleep_timer_ends_at?: string | null;

  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(240)
  sleep_timer_minutes?: number;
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

function encodeRFC5987(value: string): string {
  return encodeURIComponent(value).replace(
    /['()*]/g,
    (char) => `%${char.charCodeAt(0).toString(16).toUpperCase()}`,
  );
}

function downloadFilename(track: TrackEntity): string {
  const caption = (track.caption || track.title)
    .split('/')
    .join('_')
    .split('\\')
    .join('_')
    .replace(/[<>:"|?*\u0000-\u001f]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 120);
  return `${String(track.trackNo).padStart(3, '0')} - ${caption || 'ai-radio'}.opus`;
}

@Controller('api/v1/rooms/:roomSlug')
@UseGuards(LegacyRoomWriteGuard)
export class RadioPublicController {
  constructor(
    private readonly director: RadioDirectorService,
    private readonly catalog: TrackCatalogService,
    private readonly em: EntityManager,
    private readonly mediaClient: MediaWorkerClient,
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
      requestedTitle: body.title,
      lyricsMode: body.lyrics_mode,
      targetBpm: body.bpm,
      targetMusicalKey: body.musical_key,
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

  @Get('tracks/:trackId/download')
  async downloadTrack(
    @Param('roomSlug') roomSlug: string,
    @Param('trackId') trackId: string,
    @Res({ passthrough: true }) res: Response,
  ): Promise<StreamableFile> {
    const room = await this.em.findOneOrFail(RoomEntity, { slug: roomSlug });
    const track = await this.em.findOne(TrackEntity, {
      id: trackId,
      station: room.station.id,
    });
    if (!track || track.audioStatus !== 'available' || !track.storageKey) {
      throw new NotFoundException({
        code: 'TRACK_AUDIO_NOT_AVAILABLE',
        message: 'Track audio is not available (archived or missing asset)',
      });
    }

    const audio = await this.mediaClient.fetchAudioAsset(track.storageKey);
    if (!audio) {
      throw new NotFoundException({
        code: 'TRACK_AUDIO_NOT_AVAILABLE',
        message: 'Track audio asset could not be read from media worker',
      });
    }

    const filename = downloadFilename(track);
    res.setHeader('Content-Type', 'audio/ogg');
    res.setHeader(
      'Content-Disposition',
      `attachment; filename="ai-radio-${track.trackNo}.opus"; filename*=UTF-8''${encodeRFC5987(filename)}`,
    );
    res.setHeader('Content-Length', String(audio.length));
    res.setHeader('Cache-Control', 'no-store');
    return new StreamableFile(audio);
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

  @Patch('settings')
  updateSettings(
    @Param('roomSlug') roomSlug: string,
    @Headers('x-client-session-id') sessionHeader: string | undefined,
    @Body() body: UpdateRoomSettingsBody,
  ) {
    const sessionId = requireSessionId(sessionHeader);
    return this.director.updateRoomSettings({
      roomSlug,
      sessionId,
      patch: body,
    });
  }

  @Delete()
  async deleteRoom(
    @Param('roomSlug') roomSlug: string,
    @Headers('x-client-session-id') sessionHeader: string | undefined,
  ) {
    const sessionId = requireSessionId(sessionHeader);
    await this.director.deletePrivateRoom(roomSlug, sessionId);
    return { ok: true };
  }
}

@Controller('api/v1/private-rooms')
@UseGuards(LegacyRoomWriteGuard)
export class PrivateRoomsController {
  constructor(private readonly director: RadioDirectorService) {}

  @Post()
  createOrGet(
    @Headers('x-client-session-id') sessionHeader: string | undefined,
    @Body() body: CreatePrivateRoomBody,
  ) {
    const sessionId = requireSessionId(sessionHeader ?? body.client_session_id);
    return this.director.createOrGetPrivateRoom({
      sessionId,
      name: body.name,
      stationSlug: body.station_slug,
      personaPreset: body.persona_preset,
      djVoice: body.dj_voice,
    });
  }
}
