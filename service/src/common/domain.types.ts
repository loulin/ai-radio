import crypto from 'node:crypto';
import type { PlaybackState, RoomMode } from '../modules/station/infrastructure/entities/room.entity';
import type { TrackAudioStatus } from '../modules/catalog/infrastructure/entities/track.entity';
import type {
  RequestLyricsMode,
  RequestSourceType,
  SongRequestStatus,
  WaitPolicy,
} from '../modules/queue/infrastructure/entities/song-request.entity';
import type {
  PlayQueueItemStatus,
  PlayQueueItemType,
} from '../modules/director/infrastructure/entities/play-queue-item.entity';

// Typical streaming-era pop songs run about 3:07-3:40; 3:30 is the default
// target length for generated tracks unless a listener or operator overrides it.
export const DEFAULT_TRACK_DURATION_SEC = 210;
export const MIN_TRACK_DURATION_SEC = 15;
export const MAX_TRACK_DURATION_SEC = 300;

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
  track_no: number;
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
  requested_title: string | null;
  lyrics_mode: RequestLyricsMode;
  target_bpm: number | null;
  target_musical_key: string | null;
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

export type AmbientSoundPreset = 'none' | 'rain' | 'cafe' | 'train' | 'white_noise';
export type PersonaPreset =
  | 'late_night_companion'
  | 'casual_friend'
  | 'focus_buddy'
  | 'sleep_whisper';

export const AMBIENT_SOUND_PRESETS: readonly AmbientSoundPreset[] = [
  'none',
  'rain',
  'cafe',
  'train',
  'white_noise',
];

export const PERSONA_PRESETS: readonly PersonaPreset[] = [
  'late_night_companion',
  'casual_friend',
  'focus_buddy',
  'sleep_whisper',
];

export interface RoomSettingsDto {
  music_volume: number;
  dj_volume: number;
  ducking_db: number;
  ambient_sound: AmbientSoundPreset;
  ambient_volume: number;
  dj_voice: string | null;
  persona_preset: PersonaPreset;
  sleep_timer_ends_at: string | null;
}

export interface RoomSettingsPatch {
  music_volume?: number;
  dj_volume?: number;
  ducking_db?: number;
  ambient_sound?: AmbientSoundPreset;
  ambient_volume?: number;
  dj_voice?: string | null;
  persona_preset?: PersonaPreset;
  sleep_timer_ends_at?: string | null;
  sleep_timer_minutes?: number;
}

export const DEFAULT_ROOM_SETTINGS: RoomSettingsDto = {
  music_volume: 0.75,
  dj_volume: 1.0,
  ducking_db: -14,
  ambient_sound: 'none',
  ambient_volume: 0.3,
  dj_voice: null,
  persona_preset: 'late_night_companion',
  sleep_timer_ends_at: null,
};

function clampNumber(value: unknown, min: number, max: number, fallback: number): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) return fallback;
  return Number(Math.max(min, Math.min(max, value)).toFixed(3));
}

export function normalizeRoomSettings(raw?: RoomSettingsDto | Record<string, unknown> | null): RoomSettingsDto {
  const src = raw ?? {};
  const ambientRaw = typeof src.ambient_sound === 'string' ? src.ambient_sound : '';
  const ambient_sound: AmbientSoundPreset = (AMBIENT_SOUND_PRESETS as readonly string[]).includes(ambientRaw)
    ? (ambientRaw as AmbientSoundPreset)
    : DEFAULT_ROOM_SETTINGS.ambient_sound;

  const personaRaw = typeof src.persona_preset === 'string' ? src.persona_preset : '';
  const persona_preset: PersonaPreset = (PERSONA_PRESETS as readonly string[]).includes(personaRaw)
    ? (personaRaw as PersonaPreset)
    : DEFAULT_ROOM_SETTINGS.persona_preset;

  const dj_voice =
    typeof src.dj_voice === 'string' && src.dj_voice.trim() ? src.dj_voice.trim() : null;

  let sleep_timer_ends_at: string | null = null;
  if (typeof src.sleep_timer_ends_at === 'string' && src.sleep_timer_ends_at.trim()) {
    const parsed = Date.parse(src.sleep_timer_ends_at);
    if (!Number.isNaN(parsed)) {
      sleep_timer_ends_at = new Date(parsed).toISOString();
    }
  }

  return {
    music_volume: clampNumber(src.music_volume, 0, 1, DEFAULT_ROOM_SETTINGS.music_volume),
    dj_volume: clampNumber(src.dj_volume, 0, 1, DEFAULT_ROOM_SETTINGS.dj_volume),
    ducking_db: clampNumber(src.ducking_db, -30, 0, DEFAULT_ROOM_SETTINGS.ducking_db),
    ambient_sound,
    ambient_volume: clampNumber(src.ambient_volume, 0, 1, DEFAULT_ROOM_SETTINGS.ambient_volume),
    dj_voice,
    persona_preset,
    sleep_timer_ends_at,
  };
}

export function mergeRoomSettings(
  currentRaw: RoomSettingsDto | Record<string, unknown> | null | undefined,
  patch: RoomSettingsPatch,
): RoomSettingsDto {
  const base = normalizeRoomSettings(currentRaw);
  const next: Record<string, unknown> = { ...base };

  if (patch.music_volume !== undefined) next.music_volume = patch.music_volume;
  if (patch.dj_volume !== undefined) next.dj_volume = patch.dj_volume;
  if (patch.ducking_db !== undefined) next.ducking_db = patch.ducking_db;
  if (patch.ambient_sound !== undefined) next.ambient_sound = patch.ambient_sound;
  if (patch.ambient_volume !== undefined) next.ambient_volume = patch.ambient_volume;
  if (patch.dj_voice !== undefined) next.dj_voice = patch.dj_voice;
  if (patch.persona_preset !== undefined) next.persona_preset = patch.persona_preset;
  if (patch.sleep_timer_ends_at !== undefined) next.sleep_timer_ends_at = patch.sleep_timer_ends_at;
  if (patch.sleep_timer_minutes !== undefined) {
    const mins = Number(patch.sleep_timer_minutes);
    if (Number.isFinite(mins) && mins > 0) {
      const clampedMins = Math.min(240, Math.max(1, Math.round(mins)));
      next.sleep_timer_ends_at = new Date(Date.now() + clampedMins * 60_000).toISOString();
    } else {
      next.sleep_timer_ends_at = null;
    }
  }

  return normalizeRoomSettings(next);
}

export interface RoomSnapshotDto {
  id: string;
  slug: string;
  name: string;
  mode: RoomMode;
  owner_session_id: string | null;
  settings: RoomSettingsDto;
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
  bpm?: number | null;
  musicalKey?: string | null;
}): string {
  const durationBucket = Math.round(input.targetDurationSec / 15) * 15;
  const parts = [
    input.stationId,
    input.prompt.trim().toLowerCase().replace(/\s+/g, ' '),
    (input.lyrics ?? '').trim().toLowerCase().replace(/\s+/g, ' '),
    (input.vocalStyle ?? '').trim().toLowerCase(),
    (input.language ?? 'en').trim().toLowerCase(),
    String(durationBucket),
  ];
  // Keep legacy hashes stable when no explicit tempo/key was requested.
  if (input.bpm !== undefined && input.bpm !== null) parts.push(`bpm:${input.bpm}`);
  const musicalKey = (input.musicalKey ?? '').trim().toLowerCase();
  if (musicalKey) parts.push(`key:${musicalKey}`);
  return crypto.createHash('sha256').update(parts.join('|')).digest('hex');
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
