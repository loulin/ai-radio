import crypto from 'node:crypto';
import type { PlaybackState, RoomMode } from '../modules/station/infrastructure/entities/room.entity';
import type { TrackAudioStatus } from '../modules/catalog/infrastructure/entities/track.entity';
import type {
  RequestSourceType,
  SongRequestStatus,
  WaitPolicy,
} from '../modules/queue/infrastructure/entities/song-request.entity';
import type {
  PlayQueueItemStatus,
  PlayQueueItemType,
} from '../modules/director/infrastructure/entities/play-queue-item.entity';

export interface StationDto {
  id: string;
  slug: string;
  name: string;
  dj_persona: string;
  dj_voice: string;
  default_bpm: number;
  default_key: string;
  default_duration_sec: number;
}

export interface TrackDto {
  id: string;
  station_id: string;
  title: string;
  caption: string;
  lyrics: string | null;
  vocal_style: string | null;
  language: string;
  tags: string[];
  duration_sec: number;
  bpm: number | null;
  musical_key: string | null;
  audio_status: TrackAudioStatus;
  storage_key: string | null;
  is_pinned: boolean;
  play_count: number;
  last_played_at: string | null;
  created_at: string;
}

export interface SongRequestDto {
  id: string;
  room_id: string;
  requester_session_id: string;
  source_type: RequestSourceType;
  prompt: string;
  lyrics: string | null;
  vocal_style: string | null;
  language: string;
  target_duration_sec: number;
  wait_policy: WaitPolicy;
  status: SongRequestStatus;
  priority: number;
  queue_position: number | null;
  eta_seconds: number | null;
  result_track_id: string | null;
  created_at: string;
}

export interface PlayQueueItemDto {
  id: string;
  track: TrackDto;
  song_request_id: string | null;
  item_type: PlayQueueItemType;
  status: PlayQueueItemStatus;
  position: number;
  enqueued_by_session_id: string | null;
}

export interface MicStateDto {
  holder_session_id: string | null;
  expires_at: string | null;
}

export interface RoomSnapshotDto {
  id: string;
  slug: string;
  name: string;
  mode: RoomMode;
  version: number;
  station: StationDto;
  playback_state: PlaybackState;
  current_track: TrackDto | null;
  current_item_type: PlayQueueItemType | null;
  playback_started_at: string | null;
  elapsed_seconds: number;
  next_track: TrackDto | null;
  play_queue: PlayQueueItemDto[];
  generation_queue: SongRequestDto[];
  mic: MicStateDto;
  listener_count: number;
}

export interface RadioStateBriefDto {
  playback_state: PlaybackState;
  current_track_title: string | null;
  current_track_remaining_sec: number | null;
  next_track_title: string | null;
  generation_queue_length: number;
  next_eta_seconds: number | null;
}

export const SOURCE_PRIORITY: Record<RequestSourceType, number> = {
  voice: 100,
  text: 90,
  regenerate: 80,
  autofill: 10,
};

export const ACTIVE_REQUEST_STATUSES: readonly SongRequestStatus[] = ['queued', 'generating'];

export function computeSpecHash(input: {
  stationId: string;
  prompt: string;
  lyrics?: string | null;
  vocalStyle?: string | null;
  language?: string | null;
  targetDurationSec: number;
}): string {
  const durationBucket = Math.round(input.targetDurationSec / 15) * 15;
  const normalized = [
    input.stationId,
    input.prompt.trim().toLowerCase().replace(/\s+/g, ' '),
    (input.lyrics ?? '').trim().toLowerCase().replace(/\s+/g, ' '),
    (input.vocalStyle ?? '').trim().toLowerCase(),
    (input.language ?? 'zh').trim().toLowerCase(),
    String(durationBucket),
  ].join('|');
  return crypto.createHash('sha256').update(normalized).digest('hex');
}

export function updateThroughputEwma(
  previousRatio: number,
  actualDurationSec: number,
  generationWallSec: number,
): number {
  if (generationWallSec <= 0 || actualDurationSec <= 0) {
    return previousRatio;
  }
  const actualRatio = Math.max(0.2, Math.min(20, actualDurationSec / generationWallSec));
  const next = 0.7 * previousRatio + 0.3 * actualRatio;
  return Number(next.toFixed(3));
}

export function computeQueueEtas(params: {
  runningRemainingSec: number;
  throughputRatio: number;
  overheadSec?: number;
  queuedDurationsSec: number[];
}): number[] {
  const ratio = Math.max(0.2, params.throughputRatio);
  const overhead = params.overheadSec ?? 5;
  let acc = Math.max(0, params.runningRemainingSec);
  return params.queuedDurationsSec.map((dur) => {
    acc += dur / ratio + overhead;
    return Math.ceil(acc);
  });
}
