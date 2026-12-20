export interface LaunchTrackDto {
  id: string;
  title: string;
  caption: string;
  duration_sec: number;
  audio_path: string;
  is_ai_generated: true;
}

export interface LaunchNowTrackDto extends LaunchTrackDto {
  track_no: number;
  audio_path_opus: string;
}

export interface LaunchUpcomingSegmentDto extends LaunchNowTrackDto {
  started_at_ms: number;
  ends_at_ms: number;
}

export interface LaunchNowResponse {
  schema_version: 1;
  server_time_ms: number;
  schedule_version: number;
  track: LaunchNowTrackDto;
  started_at_ms: number;
  offset_sec: number;
  ends_at_ms: number;
  next_track: LaunchUpcomingSegmentDto | null;
  next_track_id: string | null;
  upcoming_tracks: LaunchUpcomingSegmentDto[];
}

export type LaunchRequestOutcome = 'library_match' | 'queued' | 'no_match';

export type LaunchDisabledReason =
  | 'FEATURE_DISABLED'
  | 'LIVE_GENERATION_DISABLED'
  | 'KILL_SWITCH_FORCE_LIBRARY_ONLY'
  | 'KILL_SWITCH_STOP_ALL_AI_GENERATION'
  | 'WORKER_OFFLINE'
  | 'GLOBAL_QUOTA_EXHAUSTED'
  | 'TOKEN_QUOTA_EXHAUSTED'
  | 'QUEUE_FULL'
  | 'ACTIVE_GENERATION_EXISTS'
  | 'TOKEN_TEXT_QUOTA_EXHAUSTED'
  | 'NO_LIBRARY_TRACKS'
  | 'NO_MATCH';

export type LaunchRequestState = 'queued' | 'generating' | 'scheduled';

export interface LaunchRequestSummary {
  id: string;
  status: string;
  prompt: string;
  queue_position: number | null;
  eta_seconds: number | null;
}

export interface LaunchRequestResponse {
  schema_version: 1;
  outcome: LaunchRequestOutcome;
  request_id: string;
  degraded: boolean;
  disabled_reason: LaunchDisabledReason | null;
  message: string;
  track: LaunchTrackDto | null;
  queue_position: number | null;
  eta_seconds: number | null;
  scheduled_start_at_ms: number | null;
  request: LaunchRequestSummary | null;
  similar_tracks: LaunchTrackDto[];
}

export interface LaunchLibraryItem {
  id: string;
  track_no: number;
  title: string;
  caption: string;
  duration_sec: number;
  tags: string[];
  language: string;
  vocal_style: string | null;
  lyrics?: string | null;
  play_count: number;
  is_pinned: boolean;
  audio_path: string;
  is_ai_generated: true;
}

export interface LaunchFallbackTrack {
  id: string;
  title: string;
  caption: string;
  duration_sec: number;
  is_ai_generated: true;
  audio_path: string;
}

export interface LaunchFallbackManifest {
  schema_version: 1;
  schedule_version: number;
  generated_at: string;
  epoch_ms: number;
  gap_ms: 0;
  tracks: LaunchFallbackTrack[];
}

export function audioPathForTrack(trackId: string, extension: 'm4a' | 'opus' = 'm4a'): string {
  return `/tracks/${trackId}.${extension}`;
}

export function toLaunchTrackDto(track: {
  id: string;
  title: string;
  caption: string;
  duration_sec: number;
}): LaunchTrackDto {
  return {
    id: track.id,
    title: track.title,
    caption: track.caption,
    duration_sec: track.duration_sec,
    audio_path: audioPathForTrack(track.id, 'm4a'),
    is_ai_generated: true,
  };
}
