import {
  BadRequestException,
  Body,
  Controller,
  Param,
  Post,
  UseGuards,
} from '@nestjs/common';
import {
  IsArray,
  IsBoolean,
  IsIn,
  IsNumber,
  IsObject,
  IsOptional,
  IsString,
} from 'class-validator';
import { InternalTokenGuard } from '../../common/internal-token.guard';
import { RadioDirectorService } from '../director/radio-director.service';

class VerifyMicLeaseDto {
  @IsString()
  room_slug!: string;

  @IsString()
  token!: string;
}

class ExecuteLiveToolDto {
  @IsString()
  room_slug!: string;

  @IsOptional()
  @IsString()
  session_id?: string;

  @IsOptional()
  @IsObject()
  arguments?: Record<string, unknown>;
}

class MixerEventDto {
  @IsString()
  room_slug!: string;

  @IsIn(['track_nearly_ended', 'track_ended', 'dj_speech_state'])
  event!: 'track_nearly_ended' | 'track_ended' | 'dj_speech_state';

  @IsOptional()
  @IsIn(['idle', 'listening', 'thinking', 'speaking'])
  dj_state?: 'idle' | 'listening' | 'thinking' | 'speaking';

  @IsOptional()
  @IsString()
  transcript?: string;
}

class WorkerHeartbeatDto {
  @IsString()
  worker_id!: string;

  @IsString()
  model_name!: string;

  @IsIn(['online', 'busy', 'offline'])
  status!: 'online' | 'busy' | 'offline';

  @IsOptional()
  @IsString()
  active_request_id?: string | null;
}

class LeaseNextDto {
  @IsString()
  worker_id!: string;
}

class CompleteRequestDto {
  @IsString()
  worker_id!: string;

  @IsString()
  title!: string;

  @IsString()
  storage_key!: string;

  @IsString()
  audio_codec!: string;

  @IsNumber()
  audio_size_bytes!: number;

  @IsNumber()
  actual_duration_sec!: number;

  @IsNumber()
  generation_wall_sec!: number;

  @IsOptional()
  @IsNumber()
  seed?: number | null;

  @IsOptional()
  @IsNumber()
  bpm?: number | null;

  @IsOptional()
  @IsString()
  musical_key?: string | null;

  @IsOptional()
  @IsArray()
  @IsString({ each: true })
  tags?: string[];

  @IsOptional()
  @IsString()
  lyrics?: string | null;

  @IsOptional()
  @IsIn(['llm', 'fallback', 'user'])
  title_source?: 'llm' | 'fallback' | 'user';

  @IsOptional()
  @IsIn(['user', 'llm', 'none'])
  lyrics_source?: 'user' | 'llm' | 'none';
}

class FailRequestDto {
  @IsString()
  worker_id!: string;

  @IsString()
  error_code!: string;

  @IsOptional()
  @IsBoolean()
  retryable?: boolean;
}

@Controller('internal/v1')
@UseGuards(InternalTokenGuard)
export class LiveBridgeInternalController {
  constructor(private readonly director: RadioDirectorService) {}

  @Post('live/verify-mic-lease')
  verifyMicLease(@Body() body: VerifyMicLeaseDto) {
    return this.director.verifyMicLease(body.room_slug, body.token);
  }

  @Post('live/tools/:toolName')
  async executeLiveTool(
    @Param('toolName') toolName: string,
    @Body() body: ExecuteLiveToolDto,
  ) {
    const roomSlug = body.room_slug || 'main';
    const sessionId = body.session_id || 'dj-voice-session';
    const args = body.arguments ?? {};

    switch (toolName) {
      case 'request_song': {
        const description = String(args.description ?? '').trim();
        if (!description) {
          throw new BadRequestException({ code: 'MISSING_DESCRIPTION', message: 'description is required' });
        }
        const rawLyricsMode = typeof args.lyrics_mode === 'string' ? args.lyrics_mode.trim().toLowerCase() : '';
        if (rawLyricsMode && !['default', 'generate', 'none'].includes(rawLyricsMode)) {
          throw new BadRequestException({
            code: 'INVALID_LYRICS_MODE',
            message: 'lyrics_mode must be one of default, generate, none',
          });
        }
        return this.director.submitSongRequest({
          roomSlug,
          sessionId,
          sourceType: 'voice',
          prompt: description,
          lyrics: typeof args.lyrics === 'string' ? args.lyrics : undefined,
          requestedTitle: typeof args.title === 'string' ? args.title : undefined,
          lyricsMode: rawLyricsMode
            ? (rawLyricsMode as 'default' | 'generate' | 'none')
            : undefined,
          targetBpm: typeof args.bpm === 'number' && Number.isFinite(args.bpm) ? Math.round(args.bpm) : undefined,
          targetMusicalKey: typeof args.musical_key === 'string' ? args.musical_key : undefined,
          vocalStyle: typeof args.vocal === 'string' ? args.vocal : undefined,
          language: typeof args.language === 'string' ? args.language : 'en',
          targetDurationSec: typeof args.duration === 'number' ? Math.round(args.duration) : undefined,
          waitPolicy: 'wait',
        });
      }
      case 'play_cached':
        return this.director.playCachedTrack({
          roomSlug,
          sessionId,
          trackId: typeof args.track_id === 'string' ? args.track_id : undefined,
          query: typeof args.query === 'string' ? args.query : undefined,
        });
      case 'set_wait_policy':
        return this.director.setWaitPolicy({
          roomSlug,
          requestId: typeof args.request_id === 'string' && args.request_id.trim() ? args.request_id.trim() : undefined,
          sessionId,
          policy: args.policy === 'old_first' ? 'old_first' : 'wait',
        });
      case 'get_radio_state':
        return this.director.getRadioStateBrief(roomSlug);
      case 'skip_track':
        return this.director.skipTrack(roomSlug);
      case 'pause':
        return this.director.pausePlayback(roomSlug);
      case 'resume':
        return this.director.resumePlayback(roomSlug);
      case 'set_music_volume':
        return this.director.adjustPrivateVolume({
          roomSlug,
          sessionId,
          target: 'music',
          level: typeof args.level === 'number' ? args.level : undefined,
          delta: typeof args.delta === 'number' ? args.delta : undefined,
          bypassOwnerCheck: true,
        });
      case 'set_dj_volume':
        return this.director.adjustPrivateVolume({
          roomSlug,
          sessionId,
          target: 'dj',
          level: typeof args.level === 'number' ? args.level : undefined,
          delta: typeof args.delta === 'number' ? args.delta : undefined,
          bypassOwnerCheck: true,
        });
      case 'set_ambient_sound':
        return this.director.updateRoomSettings({
          roomSlug,
          sessionId,
          patch: {
            ambient_sound: typeof args.preset === 'string' ? (args.preset as any) : undefined,
            ambient_volume: typeof args.volume === 'number' ? args.volume : undefined,
          },
          bypassOwnerCheck: true,
        });
      case 'set_sleep_timer':
        return this.director.updateRoomSettings({
          roomSlug,
          sessionId,
          patch: {
            sleep_timer_minutes: typeof args.minutes === 'number' ? args.minutes : 0,
          },
          bypassOwnerCheck: true,
        });
      case 'set_persona_preset':
        return this.director.updateRoomSettings({
          roomSlug,
          sessionId,
          patch: {
            persona_preset: typeof args.preset === 'string' ? (args.preset as any) : undefined,
          },
          bypassOwnerCheck: true,
        });
      default:
        throw new BadRequestException({ code: 'UNKNOWN_TOOL', message: `Unsupported tool: ${toolName}` });
    }
  }

  @Post('mixer/events')
  async onMixerEvent(@Body() body: MixerEventDto) {
    await this.director.handleMixerEvent({
      roomSlug: body.room_slug,
      event: body.event,
      djState: body.dj_state,
      transcript: body.transcript,
    });
    return { ok: true };
  }

  @Post('workers/heartbeat')
  async workerHeartbeat(@Body() body: WorkerHeartbeatDto) {
    await this.director.recordWorkerHeartbeat({
      workerId: body.worker_id,
      modelName: body.model_name,
      status: body.status,
      activeRequestId: body.active_request_id ?? null,
    });
    return { ok: true };
  }

  @Post('workers/lease-next')
  async leaseNext(@Body() body: LeaseNextDto) {
    const task = await this.director.leaseNextRequest(body.worker_id);
    return { task };
  }

  @Post('workers/requests/:id/complete')
  async completeRequest(
    @Param('id') requestId: string,
    @Body() body: CompleteRequestDto,
  ) {
    await this.director.completeSongRequest({
      requestId,
      workerId: body.worker_id,
      title: body.title,
      storageKey: body.storage_key,
      audioCodec: body.audio_codec,
      audioSizeBytes: body.audio_size_bytes,
      actualDurationSec: body.actual_duration_sec,
      generationWallSec: body.generation_wall_sec,
      seed: body.seed ?? null,
      bpm: body.bpm ?? null,
      musicalKey: body.musical_key ?? null,
      tags: body.tags ?? [],
      lyrics: body.lyrics ?? null,
      titleSource: body.title_source ?? null,
      lyricsSource: body.lyrics_source ?? null,
    });
    return { ok: true };
  }

  @Post('workers/requests/:id/fail')
  async failRequest(
    @Param('id') requestId: string,
    @Body() body: FailRequestDto,
  ) {
    await this.director.failSongRequest({
      requestId,
      workerId: body.worker_id,
      errorCode: body.error_code,
      retryable: body.retryable ?? true,
    });
    return { ok: true };
  }
}
