import { describe, expect, it } from 'vitest';
import { parseSongRequestResponse, type SongRequestResponse } from './api';
import {
  describeLibraryFallbackReason,
  describeRequestOutcome,
  humanizeEta,
  shouldPollRequest,
} from './requestOutcome';

function response(raw: Record<string, unknown>): SongRequestResponse {
  const parsed = parseSongRequestResponse({
    schema_version: 1,
    degraded: false,
    disabled_reason: null,
    message: '',
    similar_tracks: [],
    ...raw,
  });
  if (!parsed) throw new Error('invalid test fixture');
  return parsed;
}

const track = { id: 't1', title: 'Quiet Train', caption: 'A slow song', duration_sec: 120, audio_path: '/tracks/t1.m4a', is_ai_generated: true };
const RAW_CODES = [
  'FEATURE_DISABLED', 'LIVE_GENERATION_DISABLED', 'KILL_SWITCH_FORCE_LIBRARY_ONLY', 'KILL_SWITCH_STOP_ALL_AI_GENERATION',
  'WORKER_OFFLINE', 'GLOBAL_QUOTA_EXHAUSTED', 'TOKEN_QUOTA_EXHAUSTED', 'QUEUE_FULL', 'ACTIVE_GENERATION_EXISTS',
  'TOKEN_TEXT_QUOTA_EXHAUSTED', 'NO_LIBRARY_TRACKS', 'NO_MATCH',
];

describe('humanizeEta', () => {
  it('formats seconds, minutes and hours', () => {
    expect(humanizeEta(45)).toBe('about 45 sec');
    expect(humanizeEta(900)).toBe('about 15 min');
    expect(humanizeEta(65)).toBe('about 1 min');
    expect(humanizeEta(3900)).toBe('about 1 hr 5 min');
    expect(humanizeEta(3600)).toBe('about 1 hr');
    expect(humanizeEta(59)).toBe('about 59 sec');
  });

  it('returns null for unknown or zero ETA', () => {
    expect(humanizeEta(null)).toBeNull();
    expect(humanizeEta(undefined)).toBeNull();
    expect(humanizeEta(0)).toBeNull();
    expect(humanizeEta(-3)).toBeNull();
    expect(humanizeEta(Number.NaN)).toBeNull();
  });
});

describe('library match (not degraded)', () => {
  it('position 1: You are next and it plays right after this song', () => {
    const view = describeRequestOutcome(response({
      outcome: 'library_match', queue_position: 1, eta_seconds: 45, track,
    }));
    expect(view.tone).toBe('matched');
    expect(view.title).toBe("You're next.");
    expect(view.description).toBe('Plays right after this song — about 45 sec.');
    expect(view.trackTitle).toBe('Quiet Train');
    expect(view.etaLine).toBeNull();
    expect(view.degraded).toBe(false);
  });

  it('position 8: You are in line, with title, dynamic queue line and human ETA', () => {
    const view = describeRequestOutcome(response({
      outcome: 'library_match', queue_position: 8, eta_seconds: 900, track,
    }));
    expect(view.title).toBe("You're in line.");
    expect(view.description).toBe('One of our library picks: Quiet Train.');
    expect(view.trackTitle).toBeNull();
    expect(view.etaLine).toBe('#8 in line · about 15 min');
    expect(view.scheduled).toBe(false);
  });

  it('position 3 with unknown ETA says later in the show; hours are humanized', () => {
    expect(describeRequestOutcome(response({ outcome: 'library_match', queue_position: 3, eta_seconds: null, track })).etaLine).toBe('#3 in line · later in the show');
    expect(describeRequestOutcome(response({ outcome: 'library_match', queue_position: 12, eta_seconds: 3900, track })).etaLine).toBe('#12 in line · about 1 hr 5 min');
  });

  it('never claims it plays after the track on air unless it is position 1', () => {
    for (const position of [2, 5, 9]) {
      const view = describeRequestOutcome(response({ outcome: 'library_match', queue_position: position, eta_seconds: 600, track }));
      expect(view.description.toLowerCase()).not.toContain('after this song');
      expect(view.description.toLowerCase()).not.toContain('on air');
    }
    expect(describeRequestOutcome(response({ outcome: 'library_match', queue_position: 1, eta_seconds: 60, track })).description).toContain('after this song');
  });
});

describe('degraded library match', () => {
  it('uses a calm title, shows the track and never a DEGRADED badge or raw code', () => {
    for (const code of RAW_CODES) {
      const view = describeRequestOutcome(response({
        outcome: 'library_match', degraded: true, disabled_reason: code, queue_position: 2, eta_seconds: 300, track,
        message: `RAW SERVER PROSE ${code}`,
      }));
      expect(view.title).toBe('A library pick for now.');
      expect(view.trackTitle).toBe('Quiet Train');
      expect(view.etaLine).toBe('#2 in line · about 5 min');
      const serialised = JSON.stringify(view);
      expect(serialised).not.toContain(code);
      expect(serialised).not.toContain('RAW SERVER PROSE');
      const visibleCopy = [view.title, view.description, view.trackTitle, view.etaLine].join(' ');
      expect(visibleCopy).not.toMatch(/DEGRADED|live generation|worker|quota/i);
    }
  });

  it('maps disabled/kill/worker → not making new songs; quota → daily limit; active → already in studio', () => {
    const unavailable = "New songs aren't being made right now, so we picked the closest match from the library.";
    const limit = "You've reached today's limit for new songs, so we've queued a library pick instead.";
    const active = "You already have a song in the studio. Here's a library pick in the meantime.";
    for (const code of ['FEATURE_DISABLED', 'LIVE_GENERATION_DISABLED', 'KILL_SWITCH_FORCE_LIBRARY_ONLY', 'KILL_SWITCH_STOP_ALL_AI_GENERATION', 'WORKER_OFFLINE', 'QUEUE_FULL', 'NO_LIBRARY_TRACKS', 'SOMETHING_NEW']) {
      expect(describeLibraryFallbackReason(code)).toBe(unavailable);
      expect(describeRequestOutcome(response({ outcome: 'library_match', degraded: true, disabled_reason: code, track })).description).toBe(unavailable);
    }
    for (const code of ['TOKEN_QUOTA_EXHAUSTED', 'TOKEN_TEXT_QUOTA_EXHAUSTED', 'GLOBAL_QUOTA_EXHAUSTED']) {
      expect(describeLibraryFallbackReason(code)).toBe(limit);
    }
    expect(describeLibraryFallbackReason('ACTIVE_GENERATION_EXISTS')).toBe(active);
  });
});

describe('queued songs in the studio', () => {
  it('shows the calm studio message plus queue position and human ETA, ignoring server prose', () => {
    const view = describeRequestOutcome(response({
      outcome: 'queued', request_id: 'r1', queue_position: 2, eta_seconds: 45,
      request: { id: 'r1', status: 'queued', prompt: 'x', queue_position: 2, eta_seconds: 45 },
      message: 'Your song request is queued for live generation. Keep listening while it is being made.',
    }));
    expect(view.title).toBe('Your song is in the studio.');
    expect(view.description).toBe("We'll add it to the show as soon as it's ready.");
    expect(view.etaLine).toBe('#2 in line · about 45 sec');
    expect(JSON.stringify(view)).not.toMatch(/live generation|queued for|server/i);
    const generating = describeRequestOutcome(response({
      outcome: 'queued', request_id: 'r1', queue_position: 1, eta_seconds: 30,
      request: { id: 'r1', status: 'generating', prompt: 'x', queue_position: 1, eta_seconds: 30 },
    }));
    expect(generating.title).toBe('Your song is in the studio.');
    expect(generating.etaLine).toBe('#1 in line · about 30 sec');
  });

  it('switches to a calm confirmation once scheduled, with actual queue position when provided', () => {
    const next = describeRequestOutcome(response({
      outcome: 'queued', request_id: 'r1', queue_position: 1, eta_seconds: 20, track,
      request: { id: 'r1', status: 'scheduled', prompt: 'x', queue_position: 1, eta_seconds: 20 },
      message: 'Your generated track is ready and scheduled in the station timeline.',
    }));
    expect(next.title).toBe('Scheduled.');
    expect(next.description).toBe('It will play after the current song.');
    expect(next.trackTitle).toBe('Quiet Train');
    expect(next.etaLine).toBe('about 20 sec');
    expect(next.scheduled).toBe(true);
    expect(next.failed).toBe(false);

    const inLine = describeRequestOutcome(response({
      outcome: 'queued', request_id: 'r1', queue_position: 4, eta_seconds: 900,
      request: { id: 'r1', status: 'scheduled', prompt: 'x', queue_position: 4, eta_seconds: 900 },
    }));
    expect(inLine.title).toBe('Scheduled.');
    expect(inLine.description).toBe("It's #4 in line for the show.");
    expect(inLine.etaLine).toBe('about 15 min');
  });

  it('shows friendly retry copy when a queued song failed', () => {
    const failed = describeRequestOutcome(response({
      outcome: 'queued', request_id: 'r1',
      request: { id: 'r1', status: 'failed', prompt: 'x', queue_position: null, eta_seconds: null },
      message: 'INTERNAL_GENERATION_ERROR at worker',
    }));
    expect(failed.failed).toBe(true);
    expect(failed.tone).toBe('empty');
    expect(failed.title).toBe("That one didn't come together.");
    expect(failed.description).toContain('Try sending it again');
    expect(JSON.stringify(failed)).not.toContain('INTERNAL_GENERATION_ERROR');
    expect(JSON.stringify(failed)).not.toContain('worker');
  });

  it('decides when to keep auto-polling', () => {
    const queued = response({ outcome: 'queued', request_id: 'r1', request: { id: 'r1', status: 'queued', prompt: 'x', queue_position: 1, eta_seconds: 30 } });
    const generating = response({ outcome: 'queued', request_id: 'r1', request: { id: 'r1', status: 'generating', prompt: 'x', queue_position: 1, eta_seconds: 30 } });
    const scheduled = response({ outcome: 'queued', request_id: 'r1', request: { id: 'r1', status: 'scheduled', prompt: 'x', queue_position: 1, eta_seconds: 30 } });
    const failed = response({ outcome: 'no_match', request_id: 'r1', request: { id: 'r1', status: 'failed', prompt: 'x', queue_position: null, eta_seconds: null } });
    const matched = response({ outcome: 'library_match', request_id: 'r1', queue_position: 1, track });
    expect(shouldPollRequest(queued)).toBe(true);
    expect(shouldPollRequest(generating)).toBe(true);
    expect(shouldPollRequest(scheduled)).toBe(false);
    expect(shouldPollRequest(failed)).toBe(false);
    expect(shouldPollRequest(matched)).toBe(false);
    expect(shouldPollRequest(response({ outcome: 'queued' }))).toBe(false);
    expect(shouldPollRequest(null)).toBe(false);
  });
});

describe('no match', () => {
  it('uses the short friendly copy and never the server prose or raw reason', () => {
    for (const code of ['NO_MATCH', 'WORKER_OFFLINE', 'TOKEN_TEXT_QUOTA_EXHAUSTED', 'NO_LIBRARY_TRACKS']) {
      const view = describeRequestOutcome(response({
        outcome: 'no_match', degraded: true, disabled_reason: code,
        message: 'Live generation did not complete. RAW SERVER PROSE.',
      }));
      expect(view.tone).toBe('empty');
      expect(view.title).toBe('No match for that one yet.');
      expect(view.description).toBe('Try a mood, a genre, or an instrument — or rephrase it.');
      expect(view.trackTitle).toBeNull();
      expect(view.etaLine).toBeNull();
      const serialised = JSON.stringify(view);
      expect(serialised).not.toContain(code);
      expect(serialised).not.toContain('RAW SERVER PROSE');
    }
  });

  it('uses friendly retry copy when an existing request ended as failed', () => {
    const view = describeRequestOutcome(response({
      outcome: 'no_match', degraded: true, disabled_reason: 'NO_MATCH',
      request: { id: 'r1', status: 'failed', prompt: 'x', queue_position: null, eta_seconds: null },
    }));
    expect(view.failed).toBe(true);
    expect(view.title).toBe('That one didn\'t come together.');
    expect(view.description).toContain('Try sending it again');
  });

  it('turns a no-match with similar tracks into optional close picks instead of a dead end', () => {
    const view = describeRequestOutcome(response({
      outcome: 'no_match', degraded: true, disabled_reason: 'NO_MATCH',
      similar_tracks: [{ id: 'cand-1', title: 'Almost Train', caption: 'A slower take', duration_sec: 90, audio_path: '/tracks/cand-1.m4a', is_ai_generated: true }],
    }));
    expect(view.tone).toBe('suggested');
    expect(view.title).toBe('Nothing exact, but these are close.');
    expect(view.description).toBe('Pick one of these library songs to add it to the show.');
    expect(view.failed).toBe(false);
    expect(view.trackTitle).toBeNull();
    expect(JSON.stringify(view)).not.toContain('NO_MATCH');
  });

  it('stops polling on completed as well as scheduled and failed, and presents it as scheduled', () => {
    const base = {
      outcome: 'queued', request_id: 'r1', degraded: false, disabled_reason: null, message: '',
      track: null, queue_position: 1, eta_seconds: 20, scheduled_start_at_ms: 1,
      request: { id: 'r1', status: 'queued', prompt: 'x', queue_position: 1, eta_seconds: 20 },
    };
    const pending = response(base);
    expect(shouldPollRequest(pending)).toBe(true);
    for (const status of ['scheduled', 'completed', 'failed'] as const) {
      const terminal = response({ ...base, request: { ...base.request, status } });
      expect(shouldPollRequest(terminal)).toBe(false);
    }
    const completed = describeRequestOutcome(response({ ...base, request: { ...base.request, status: 'completed' }, track }));
    expect(completed.scheduled).toBe(true);
    expect(completed.title).toBe('Scheduled.');
    expect(completed.trackTitle).toBe('Quiet Train');
  });
});
