export type PlaybackState = 'idle' | 'playing' | 'dj_holding' | 'paused';
export type TrackAudioStatus = 'pending' | 'available' | 'evicted';
export type WaitPolicy = 'wait' | 'old_first';
export type SongRequestStatus =
  | 'queued'
  | 'generating'
  | 'ready'
  | 'playing'
  | 'played'
  | 'cancelled'
  | 'failed';
export type DjState = 'idle' | 'listening' | 'thinking' | 'speaking';
export type PlayQueueItemType = 'requested' | 'cached_fallback' | 'replay' | 'autofill';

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
  source_type: 'voice' | 'text' | 'regenerate' | 'autofill';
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
  status: 'queued' | 'playing' | 'played' | 'skipped';
  position: number;
  enqueued_by_session_id: string | null;
}

export type AmbientSoundPreset = 'none' | 'rain' | 'cafe' | 'train' | 'white_noise';
export type PersonaPreset =
  | 'late_night_companion'
  | 'casual_friend'
  | 'focus_buddy'
  | 'sleep_whisper';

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

export type RoomSettingsPatch = Partial<RoomSettingsDto> & {
  sleep_timer_minutes?: number;
};

export interface RoomSnapshotDto {
  id: string;
  slug: string;
  name: string;
  mode: 'public' | 'private';
  owner_session_id?: string | null;
  settings?: RoomSettingsDto;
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
  mic: {
    holder_session_id: string | null;
    expires_at: string | null;
  };
  listener_count: number;
}

export interface CreatePrivateRoomResponse {
  room: RoomSnapshotDto;
  created: boolean;
}

export interface CreateSongRequestResponse {
  outcome: 'cache_hit' | 'queued';
  request?: SongRequestDto;
  reused_track?: TrackDto;
  similar_tracks: TrackDto[];
}

export interface MicAcquireResponse {
  mic_lease_token: string;
  expires_at: string;
  room_id: string;
}

export interface ProblemDetailsError {
  type: string;
  title: string;
  status: number;
  detail: string;
  code?: string;
}
