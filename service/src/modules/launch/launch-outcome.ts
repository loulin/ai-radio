import type { KillSwitch, LaunchFlags } from './launch-config';
import type {
  LaunchDisabledReason,
  LaunchRequestResponse,
  LaunchTrackDto,
} from './launch.types';

export interface GenerationAssessmentInput {
  flags: LaunchFlags;
  killSwitch: KillSwitch;
  workerOnline: boolean;
  /** Undefined while assessing before counters are reserved. */
  globalQuotaAllowed?: boolean;
  tokenQuotaAllowed?: boolean;
  queueDepth: number;
  activeGenerationExists: boolean;
}

/**
 * Server-side ordering of live-generation gates. Every submission re-evaluates
 * this against the latest runtime config and atomic counters.
 */
export function determineGenerationBlocker(input: GenerationAssessmentInput): LaunchDisabledReason | null {
  if (input.killSwitch.force_library_only) return 'KILL_SWITCH_FORCE_LIBRARY_ONLY';
  if (input.killSwitch.stop_all_ai_generation) return 'KILL_SWITCH_STOP_ALL_AI_GENERATION';
  const live = input.flags.live_song_generation;
  if (!live.enabled) return 'LIVE_GENERATION_DISABLED';
  if (!input.workerOnline) return 'WORKER_OFFLINE';
  if (input.globalQuotaAllowed === false) return 'GLOBAL_QUOTA_EXHAUSTED';
  if (input.tokenQuotaAllowed === false) return 'TOKEN_QUOTA_EXHAUSTED';
  if (input.queueDepth >= live.max_queue_depth) return 'QUEUE_FULL';
  if (input.activeGenerationExists) return 'ACTIVE_GENERATION_EXISTS';
  return null;
}

export function describeDisabledReason(reason: LaunchDisabledReason): string {
  switch (reason) {
    case 'LIVE_GENERATION_DISABLED':
      return 'Live song generation is currently turned off; using the music library instead.';
    case 'KILL_SWITCH_FORCE_LIBRARY_ONLY':
      return 'The station is temporarily running in library-only mode; using the music library instead.';
    case 'KILL_SWITCH_STOP_ALL_AI_GENERATION':
      return 'AI generation is temporarily paused by the station kill switch; using the music library instead.';
    case 'WORKER_OFFLINE':
      return 'The live generation worker is offline; using the music library instead.';
    case 'GLOBAL_QUOTA_EXHAUSTED':
      return "Today's live-generation quota for the whole station is used up; using the music library instead.";
    case 'TOKEN_QUOTA_EXHAUSTED':
      return "You have reached today's live-generation limit; using the music library instead.";
    case 'QUEUE_FULL':
      return 'The live-generation queue is full right now; using the music library instead.';
    case 'ACTIVE_GENERATION_EXISTS':
      return 'You already have a song being generated; using the music library instead.';
    case 'TOKEN_TEXT_QUOTA_EXHAUSTED':
      return "You have reached today's song-request limit; using the music library instead.";
    case 'NO_LIBRARY_TRACKS':
      return 'The music library is empty right now and live generation is unavailable.';
    case 'NO_MATCH':
      return 'No matching track was found and the live generation did not complete.';
    default:
      return 'Live generation is unavailable; using the music library instead.';
  }
}

function etaSecondsUntil(scheduledStartAtMs: number | null, nowMs: number): number | null {
  if (scheduledStartAtMs === null) return null;
  return Math.max(0, Math.ceil((scheduledStartAtMs - nowMs) / 1000));
}

export function buildLibraryMatchResponse(params: {
  requestId: string;
  prompt: string;
  track: LaunchTrackDto;
  degraded: boolean;
  disabledReason: LaunchDisabledReason | null;
  queuePosition: number;
  scheduledStartAtMs: number | null;
  nowMs: number;
  message: string;
}): LaunchRequestResponse {
  const etaSeconds = etaSecondsUntil(params.scheduledStartAtMs, params.nowMs);
  return {
    schema_version: 1,
    outcome: 'library_match',
    request_id: params.requestId,
    degraded: params.degraded,
    disabled_reason: params.disabledReason,
    message: params.message,
    track: params.track,
    queue_position: params.queuePosition,
    eta_seconds: etaSeconds,
    scheduled_start_at_ms: params.scheduledStartAtMs,
    request: {
      id: params.requestId,
      status: 'scheduled',
      prompt: params.prompt,
      queue_position: params.queuePosition,
      eta_seconds: etaSeconds,
    },
    similar_tracks: [],
  };
}

export function buildQueuedResponse(params: {
  requestId: string;
  prompt: string;
  state: 'queued' | 'generating';
  queuePosition: number;
  etaSeconds: number;
}): LaunchRequestResponse {
  return {
    schema_version: 1,
    outcome: 'queued',
    request_id: params.requestId,
    degraded: false,
    disabled_reason: null,
    message: 'Your song request is queued for live generation. Keep listening while it is being made.',
    track: null,
    queue_position: params.queuePosition,
    eta_seconds: params.etaSeconds,
    scheduled_start_at_ms: null,
    request: {
      id: params.requestId,
      status: params.state,
      prompt: params.prompt,
      queue_position: params.queuePosition,
      eta_seconds: params.etaSeconds,
    },
    similar_tracks: [],
  };
}

export function buildCompletedGenerationResponse(params: {
  requestId: string;
  prompt: string;
  track: LaunchTrackDto;
  queuePosition: number | null;
  scheduledStartAtMs: number | null;
  nowMs: number;
}): LaunchRequestResponse {
  const etaSeconds = etaSecondsUntil(params.scheduledStartAtMs, params.nowMs);
  return {
    schema_version: 1,
    outcome: 'queued',
    request_id: params.requestId,
    degraded: false,
    disabled_reason: null,
    message: 'Your generated track is ready and scheduled in the station timeline.',
    track: params.track,
    queue_position: params.queuePosition,
    eta_seconds: etaSeconds,
    scheduled_start_at_ms: params.scheduledStartAtMs,
    request: {
      id: params.requestId,
      status: 'scheduled',
      prompt: params.prompt,
      queue_position: params.queuePosition,
      eta_seconds: etaSeconds,
    },
    similar_tracks: [],
  };
}

export function buildNoMatchResponse(params: {
  requestId: string;
  disabledReason: LaunchDisabledReason;
  message?: string;
  /** Up to three real library tracks the listener may request by id instead. */
  similarTracks?: LaunchTrackDto[];
}): LaunchRequestResponse {
  return {
    schema_version: 1,
    outcome: 'no_match',
    request_id: params.requestId,
    degraded: true,
    disabled_reason: params.disabledReason,
    message: params.message ?? describeDisabledReason(params.disabledReason),
    track: null,
    queue_position: null,
    eta_seconds: null,
    scheduled_start_at_ms: null,
    request: null,
    similar_tracks: params.similarTracks ?? [],
  };
}

export function buildFailedGenerationResponse(params: {
  requestId: string;
  prompt: string;
  errorCode?: string | null;
}): LaunchRequestResponse {
  return {
    schema_version: 1,
    outcome: 'no_match',
    request_id: params.requestId,
    degraded: true,
    disabled_reason: 'NO_MATCH',
    message: 'Live generation did not complete. Please try again later or request something from the library.',
    track: null,
    queue_position: null,
    eta_seconds: null,
    scheduled_start_at_ms: null,
    request: {
      id: params.requestId,
      status: 'failed',
      prompt: params.prompt,
      queue_position: null,
      eta_seconds: null,
    },
    similar_tracks: [],
  };
}

export function degradedLibraryMessage(reason: LaunchDisabledReason): string {
  return `${describeDisabledReason(reason)} Playing a library track instead.`;
}
