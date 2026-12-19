import { createDefaultRuntimeConfig } from './launch-config';
import {
  buildCompletedGenerationResponse,
  buildFailedGenerationResponse,
  buildLibraryMatchResponse,
  buildNoMatchResponse,
  buildQueuedResponse,
  degradedLibraryMessage,
  determineGenerationBlocker,
  type GenerationAssessmentInput,
} from './launch-outcome';
import { attemptCounter, releaseCounter } from './launch-counters';

function assessment(overrides: Partial<GenerationAssessmentInput> = {}): GenerationAssessmentInput {
  const flags = createDefaultRuntimeConfig().flags;
  return {
    flags,
    killSwitch: { stop_all_ai_generation: false, stop_voice_call_in: false, force_library_only: false },
    workerOnline: true,
    queueDepth: 0,
    activeGenerationExists: false,
    ...overrides,
  };
}

describe('live generation gate ordering / disabled reasons', () => {
  it('returns LIVE_GENERATION_DISABLED by default (flag off)', () => {
    expect(determineGenerationBlocker(assessment())).toBe('LIVE_GENERATION_DISABLED');
  });

  it('honours kill switches before flags and quotas', () => {
    expect(
      determineGenerationBlocker(
        assessment({
          killSwitch: { stop_all_ai_generation: false, stop_voice_call_in: false, force_library_only: true },
        }),
      ),
    ).toBe('KILL_SWITCH_FORCE_LIBRARY_ONLY');
    expect(
      determineGenerationBlocker(
        assessment({
          killSwitch: { stop_all_ai_generation: true, stop_voice_call_in: false, force_library_only: false },
        }),
      ),
    ).toBe('KILL_SWITCH_STOP_ALL_AI_GENERATION');
  });

  it('enumerates every quota/worker/queue blocker in order', () => {
    const live = createDefaultRuntimeConfig().flags;
    live.live_song_generation.enabled = true;
    const enabled = { flags: live };
    expect(determineGenerationBlocker(assessment({ ...enabled, workerOnline: false }))).toBe('WORKER_OFFLINE');
    expect(determineGenerationBlocker(assessment({ ...enabled, globalQuotaAllowed: false }))).toBe(
      'GLOBAL_QUOTA_EXHAUSTED',
    );
    expect(determineGenerationBlocker(assessment({ ...enabled, tokenQuotaAllowed: false }))).toBe(
      'TOKEN_QUOTA_EXHAUSTED',
    );
    expect(determineGenerationBlocker(assessment({ ...enabled, queueDepth: 3 }))).toBe('QUEUE_FULL');
    expect(determineGenerationBlocker(assessment({ ...enabled, activeGenerationExists: true }))).toBe(
      'ACTIVE_GENERATION_EXISTS',
    );
    expect(determineGenerationBlocker(assessment(enabled))).toBeNull();
  });

  it('does not gate live generation on the legacy text-request counter', () => {
    const flags = createDefaultRuntimeConfig().flags;
    flags.live_song_generation.enabled = true;
    // text_song_request.max_per_token_per_day is kept only for contract
    // compatibility; library matches are free and never exhaust live generation.
    flags.text_song_request.max_per_token_per_day = 0;
    expect(determineGenerationBlocker(assessment({ flags }))).toBeNull();
    expect(assessment()).not.toHaveProperty('tokenTextQuotaExhausted');
  });
});

describe('request response builders', () => {
  const track = {
    id: 'c4f5ff70-d658-4d99-8680-64755fc5260b',
    title: 'Rainy City',
    caption: '雨夜城市民谣',
    duration_sec: 209.37,
    audio_path: '/tracks/c4f5ff70-d658-4d99-8680-64755fc5260b.m4a',
    is_ai_generated: true as const,
  };

  it('maps a direct library match to a scheduled next-track response', () => {
    const response = buildLibraryMatchResponse({
      requestId: 'req-1',
      prompt: '雨夜民谣',
      track,
      degraded: false,
      disabledReason: null,
      queuePosition: 1,
      scheduledStartAtMs: 1_766_114_000_000,
      nowMs: 1_766_113_902_000,
      message: 'matched',
    });
    expect(response).toMatchObject({
      schema_version: 1,
      outcome: 'library_match',
      request_id: 'req-1',
      degraded: false,
      disabled_reason: null,
      track,
      queue_position: 1,
      eta_seconds: 98,
      scheduled_start_at_ms: 1_766_114_000_000,
      request: { id: 'req-1', status: 'scheduled', prompt: '雨夜民谣', queue_position: 1, eta_seconds: 98 },
      similar_tracks: [],
    });
  });

  it('maps degraded fallback to library_match with explicit reason', () => {
    const response = buildLibraryMatchResponse({
      requestId: 'req-2',
      prompt: 'obscure prompt',
      track,
      degraded: true,
      disabledReason: 'LIVE_GENERATION_DISABLED',
      queuePosition: 2,
      scheduledStartAtMs: null,
      nowMs: 1000,
      message: degradedLibraryMessage('LIVE_GENERATION_DISABLED'),
    });
    expect(response.outcome).toBe('library_match');
    expect(response.degraded).toBe(true);
    expect(response.disabled_reason).toBe('LIVE_GENERATION_DISABLED');
    expect(response.message).toContain('library');
    expect(response.eta_seconds).toBeNull();
  });

  it('maps queued, completed and failed generation states', () => {
    const queued = buildQueuedResponse({
      requestId: 'req-3',
      prompt: 'a new song',
      state: 'queued',
      queuePosition: 1,
      etaSeconds: 45,
    });
    expect(queued).toMatchObject({
      outcome: 'queued',
      degraded: false,
      disabled_reason: null,
      track: null,
      queue_position: 1,
      eta_seconds: 45,
      request: { id: 'req-3', status: 'queued', prompt: 'a new song', queue_position: 1, eta_seconds: 45 },
    });
    const completed = buildCompletedGenerationResponse({
      requestId: 'req-3',
      prompt: 'a new song',
      track,
      queuePosition: 1,
      scheduledStartAtMs: 5000,
      nowMs: 2000,
    });
    expect(completed.outcome).toBe('queued');
    expect(completed.track).toEqual(track);
    expect(completed.request?.status).toBe('scheduled');
    expect(completed.eta_seconds).toBe(3);
    const failed = buildFailedGenerationResponse({ requestId: 'req-3', prompt: 'a new song' });
    expect(failed).toMatchObject({
      outcome: 'no_match',
      degraded: true,
      disabled_reason: 'NO_MATCH',
      track: null,
      request: { status: 'failed' },
    });
  });

  it('maps no_match without a library fallback', () => {
    const response = buildNoMatchResponse({ requestId: 'req-4', disabledReason: 'NO_LIBRARY_TRACKS' });
    expect(response).toMatchObject({
      outcome: 'no_match',
      request_id: 'req-4',
      degraded: true,
      disabled_reason: 'NO_LIBRARY_TRACKS',
      track: null,
      request: null,
      similar_tracks: [],
    });
  });

  it('returns up to the supplied similar_tracks as real LaunchTrackDto candidates on no_match', () => {
    const candidates = [
      track,
      { ...track, id: 'd3f5ff70-d658-4d99-8680-64755fc5260c', title: 'Quiet Pages' },
      { ...track, id: 'e3f5ff70-d658-4d99-8680-64755fc5260c', title: 'Warm Cup' },
    ];
    const response = buildNoMatchResponse({
      requestId: 'req-5',
      disabledReason: 'LIVE_GENERATION_DISABLED',
      message: 'No matching track was found in the library.',
      similarTracks: candidates,
    });
    expect(response.outcome).toBe('no_match');
    expect(response.track).toBeNull();
    expect(response.similar_tracks).toEqual(candidates);
    expect(response.similar_tracks[0]).toHaveProperty('id');
    expect(response.similar_tracks[0]).toHaveProperty('audio_path');
    expect(response.similar_tracks[0]).toHaveProperty('is_ai_generated', true);
    expect(response.request).toBeNull();
  });
});

describe('atomic counter mathematics', () => {
  it('never exceeds the limit under attempts', () => {
    let count = 0;
    const results = [];
    for (let i = 0; i < 8; i += 1) {
      const attempt = attemptCounter(count, 5);
      results.push(attempt.allowed);
      count = attempt.count;
    }
    expect(results).toEqual([true, true, true, true, true, false, false, false]);
    expect(count).toBe(5);
  });

  it('compensates failed reservations and clamps at zero', () => {
    expect(releaseCounter(3)).toBe(2);
    expect(releaseCounter(0)).toBe(0);
    expect(attemptCounter(0, 0)).toEqual({ allowed: false, count: 0 });
  });
});
