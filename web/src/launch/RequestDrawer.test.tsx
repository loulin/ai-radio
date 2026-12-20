import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { REQUEST_POLL_MAX_ATTEMPTS, REQUEST_POLL_MS, RequestDrawer } from './RequestDrawer';
import { GuestSession } from './session';

(globalThis as unknown as { IS_REACT_ACT_ENVIRONMENT: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const sessionResponse = { schema_version: 1, token_id: 'tid-1', expires_at: '2027-01-18T00:00:00Z' };
const TEST_POLL_MS = 80;
const track = { id: 't1', title: 'Quiet Train', caption: 'A slow song', duration_sec: 120, audio_path: '/tracks/t1.m4a', is_ai_generated: true };

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json' } });
}

function queuedResponse(): Record<string, unknown> {
  return {
    schema_version: 1, outcome: 'queued', request_id: 'req-1', degraded: false, disabled_reason: null,
    message: 'Your song request is queued for live generation. Keep listening while it is being made.',
    track: null, queue_position: 2, eta_seconds: 45, scheduled_start_at_ms: null,
    request: { id: 'req-1', status: 'queued', prompt: 'x', queue_position: 2, eta_seconds: 45 },
    similar_tracks: [],
  };
}

function scheduledResponse(position = 1): Record<string, unknown> {
  return {
    schema_version: 1, outcome: 'queued', request_id: 'req-1', degraded: false, disabled_reason: null,
    message: 'Your generated track is ready and scheduled in the station timeline.',
    track, queue_position: position, eta_seconds: 25, scheduled_start_at_ms: 1766114000000,
    request: { id: 'req-1', status: 'scheduled', prompt: 'x', queue_position: position, eta_seconds: 25 },
    similar_tracks: [],
  };
}

function completedResponse(position = 1): Record<string, unknown> {
  const base = scheduledResponse(position);
  const request = base.request as Record<string, unknown>;
  return { ...base, request: { ...request, status: 'completed' } };
}

let container: HTMLDivElement;
let root: Root | null = null;
let fetchMock: ReturnType<typeof vi.fn>;
let session: GuestSession;
let onClose: ReturnType<typeof vi.fn>;
let postResponse: Record<string, unknown>;
let statusQueue: Array<() => Response>;
let statusCalls: number;
let lastPostInit: RequestInit | undefined;
let postInits: RequestInit[];
let postQueue: Array<Record<string, unknown>>;

async function flush(ms = 4): Promise<void> {
  await act(async () => { await new Promise((resolve) => setTimeout(resolve, ms)); });
}

async function waitFor(condition: () => boolean, tries = 80): Promise<void> {
  for (let i = 0; i < tries; i += 1) {
    if (condition()) return;
    await flush(4);
  }
  throw new Error('waitFor timed out');
}

async function mount(pollMs = TEST_POLL_MS): Promise<void> {
  await act(async () => {
    root?.render(
      <RequestDrawer
        apiOrigin="http://127.0.0.1:3300"
        webOrigin="http://127.0.0.1:3320"
        flag={{ enabled: true, mode: 'library_match' }}
        session={session}
        onClose={onClose as unknown as () => void}
        pollMs={pollMs}
      />,
    );
  });
  await flush(4);
}

async function fillPrompt(text: string): Promise<void> {
  const el = container.querySelector<HTMLTextAreaElement>('[data-testid="request-prompt"]') as HTMLTextAreaElement;
  await act(async () => {
    const setter = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')?.set;
    setter?.call(el, text);
    el.dispatchEvent(new Event('input', { bubbles: true }));
  });
}

async function submit(): Promise<void> {
  const button = container.querySelector<HTMLButtonElement>('[data-testid="request-submit"]') as HTMLButtonElement;
  await act(async () => {
    button.click();
  });
  await flush(8);
}

function resultText(): string {
  return container.querySelector('[data-testid="request-result"]')?.textContent ?? '';
}

beforeEach(() => {
  onClose = vi.fn();
  postResponse = queuedResponse();
  statusQueue = [];
  statusCalls = 0;
  lastPostInit = undefined;
  postInits = [];
  postQueue = [];
  fetchMock = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = String(input);
    if (url.endsWith('/v1/session')) return json(sessionResponse);
    if (url.endsWith('/v1/requests') && init?.method === 'POST') {
      lastPostInit = init;
      postInits.push(init);
      return json(postQueue.shift() ?? postResponse);
    }
    if (url.includes('/v1/requests/')) {
      statusCalls += 1;
      const next = statusQueue.shift();
      return next ? next() : json({ title: 'Not found', status: 404, code: 'REQUEST_NOT_FOUND' }, 404);
    }
    return json({ title: 'Not found', status: 404 }, 404);
  });
  vi.stubGlobal('fetch', fetchMock);
  session = new GuestSession({ apiOrigin: 'http://127.0.0.1:3300', fetchImpl: fetchMock as unknown as typeof fetch });
  document.body.innerHTML = '<div id="app"></div>';
  container = document.getElementById('app') as HTMLDivElement;
  root = createRoot(container);
});

describe('RequestDrawer bounded polling and terminal completed status', () => {
  it('stops after 120 automatic checks and offers a manual recheck', async () => {
    for (let index = 0; index < REQUEST_POLL_MAX_ATTEMPTS; index += 1) {
      statusQueue.push(() => json(queuedResponse()));
    }
    await mount(1);
    await fillPrompt('A slow song for the last train home');
    await submit();
    await waitFor(() => container.querySelector('[data-testid="request-result"]') !== null);
    await waitFor(() => container.querySelector('[data-testid="request-poll-exhausted"]') !== null, 400);
    expect(statusCalls).toBe(REQUEST_POLL_MAX_ATTEMPTS);
    const exhausted = container.querySelector('[data-testid="request-poll-exhausted"]')?.textContent ?? '';
    expect(exhausted).toContain('Automatic updates are paused');
    expect(exhausted).toContain('try again manually');
    expect(exhausted).not.toContain('Trying again in a moment');
    await flush(20);
    expect(statusCalls).toBe(REQUEST_POLL_MAX_ATTEMPTS);

    statusQueue.push(() => json(completedResponse()));
    const retry = container.querySelector<HTMLButtonElement>('[data-testid="request-poll-retry"]') as HTMLButtonElement;
    await act(async () => { retry.click(); });
    await waitFor(() => container.querySelector('[data-testid="request-result-title"]')?.textContent === 'Scheduled.');
    expect(statusCalls).toBe(REQUEST_POLL_MAX_ATTEMPTS + 1);
    expect(container.querySelector('[data-testid="request-result"]')?.getAttribute('data-request-status')).toBe('completed');
    expect(container.querySelector('[data-testid="request-poll-exhausted"]')).toBeNull();
    await flush(20);
    expect(statusCalls).toBe(REQUEST_POLL_MAX_ATTEMPTS + 1);
  });

  it('treats completed as terminal and shows the scheduled confirmation', async () => {
    statusQueue = [() => json(completedResponse())];
    await mount();
    await fillPrompt('Rain on a city window at 3am');
    await submit();
    await waitFor(() => container.querySelector('[data-testid="request-result-title"]')?.textContent === 'Scheduled.');
    expect(container.querySelector('[data-testid="request-result"]')?.getAttribute('data-request-status')).toBe('completed');
    expect(statusCalls).toBe(1);
    await flush(TEST_POLL_MS * 3);
    expect(statusCalls).toBe(1);
  });
});

afterEach(async () => {
  await act(async () => { root?.unmount(); });
  root = null;
  vi.unstubAllGlobals();
});

describe('RequestDrawer copy and prompt-only fields', () => {
  it('is simply titled Request a song, has a short human intro, no upfront quota copy and no dead options', async () => {
    await mount();
    const drawer = container.querySelector('[data-testid="request-drawer"]') as HTMLElement;
    const text = drawer.textContent ?? '';
    expect(drawer.querySelector('#request-drawer-title')?.textContent).toBe('Request a song');
    expect(text).toContain("Tell us a mood, a scene, or a feeling. We'll take it from there.");
    expect(text).not.toMatch(/TEXT SONG REQUEST|library first|live generation|guest session|per guest|requests per day|quota|generation/i);
    expect(container.querySelector('[data-testid="request-submit"]')).not.toBeNull();
    expect((container.querySelector('[data-testid="request-submit"]') as HTMLButtonElement).disabled).toBe(true);
    expect(container.querySelectorAll('.launch-idea-chip')).toHaveLength(3);
    expect(text).not.toContain('Style or voice');
    expect(text).not.toContain('More options');
    expect(text).not.toContain('All optional');
    expect(text).not.toContain('Length');
    expect(container.querySelector('[data-testid="request-more"]')).toBeNull();
    expect(container.querySelector('[data-testid="request-style"]')).toBeNull();
    expect(container.querySelector('[data-testid="request-language"]')).toBeNull();
    expect(container.querySelector('[data-testid="request-duration"]')).toBeNull();
    expect(container.querySelector('#request-advanced')).toBeNull();
  });

  it('submits literally only the trimmed prompt and keeps the idempotency key', async () => {
    await mount();
    await act(async () => {
      (container.querySelectorAll<HTMLButtonElement>('.launch-idea-chip')[0]).click();
    });
    await submit();
    await waitFor(() => container.querySelector('[data-testid="request-result"]') !== null);
    expect(postInits).toHaveLength(1);
    expect(JSON.parse(String(postInits[0]?.body))).toEqual({ prompt: 'A slow song for the last train home' });
    expect(Object.keys(JSON.parse(String(postInits[0]?.body)) as Record<string, unknown>)).toEqual(['prompt']);
    expect(new Headers(postInits[0]?.headers).get('Idempotency-Key')).toBeTruthy();
  });
});

describe('RequestDrawer outcomes and auto-polling', () => {
  it('library match in position 8: says You are in line with dynamic queue line, and never says after the track on air', async () => {
    postResponse = {
      schema_version: 1, outcome: 'library_match', request_id: 'req-match', degraded: false, disabled_reason: null,
      message: 'Matched an existing generated track in the library and scheduled it next.',
      track, queue_position: 8, eta_seconds: 900, scheduled_start_at_ms: null,
      request: { id: 'req-match', status: 'scheduled', prompt: 'x', queue_position: 8, eta_seconds: 900 },
      similar_tracks: [],
    };
    await mount();
    await fillPrompt('A slow song for the last train home');
    await submit();
    await waitFor(() => container.querySelector('[data-testid="request-result"]') !== null);
    expect(container.querySelector('[data-testid="request-result-title"]')?.textContent).toBe("You're in line.");
    expect(container.querySelector('[data-testid="request-result-description"]')?.textContent).toBe('One of our library picks: Quiet Train.');
    expect(container.querySelector('[data-testid="request-result-eta"]')?.textContent).toBe('#8 in line · about 15 min');
    const text = resultText();
    expect(text).not.toMatch(/after the track on air|after this song|DEGRADED|disabled_reason|library first|live generation/i);
    expect(text).not.toContain('Quiet Train. Quiet Train');
    const key = new Headers(lastPostInit?.headers).get('Idempotency-Key');
    expect(key).toBeTruthy();
    await flush(TEST_POLL_MS * 2 + 20);
    expect(statusCalls).toBe(0);
  });

  it('degraded library match explains why in human terms and never leaks the raw code or server prose', async () => {
    postResponse = {
      schema_version: 1, outcome: 'library_match', request_id: 'req-deg', degraded: true, disabled_reason: 'TOKEN_TEXT_QUOTA_EXHAUSTED',
      message: "You have reached today's song-request limit; using the music library instead.",
      track, queue_position: 1, eta_seconds: 120, scheduled_start_at_ms: null,
      request: { id: 'req-deg', status: 'scheduled', prompt: 'x', queue_position: 1, eta_seconds: 120 },
      similar_tracks: [],
    };
    await mount();
    await fillPrompt('Something warm for tomorrow');
    await submit();
    await waitFor(() => container.querySelector('[data-testid="request-result"]') !== null);
    expect(container.querySelector('[data-testid="request-result-title"]')?.textContent).toBe('A library pick for now.');
    expect(container.querySelector('[data-testid="request-result-description"]')?.textContent).toBe("You've reached today's limit for new songs, so we've queued a library pick instead.");
    expect(container.querySelector('[data-testid="request-result-track"]')?.textContent).toBe('Quiet Train');
    const text = resultText();
    expect(text).not.toMatch(/DEGRADED|TOKEN_TEXT_QUOTA_EXHAUSTED|disabled_reason|quota|song-request limit|library first/i);
    expect(text).not.toContain('RAW SERVER PROSE');
  });

  it('auto-polls a queued song in place, shows a calm Scheduled confirmation, and stops polling afterwards', async () => {
    statusQueue = [() => json(scheduledResponse(1))];
    await mount();
    await fillPrompt('A slow, warm song for the last train home');
    await submit();
    await waitFor(() => container.querySelector('[data-testid="request-result"]') !== null);
    expect(container.querySelector('[data-testid="request-result-title"]')?.textContent).toBe('Your song is in the studio.');
    expect(container.querySelector('[data-testid="request-result-description"]')?.textContent).toBe("We'll add it to the show as soon as it's ready.");
    expect(container.querySelector('[data-testid="request-result-eta"]')?.textContent).toBe('#2 in line · about 45 sec');
    const queuedText = container.querySelector('[data-testid="request-drawer"]')?.textContent ?? '';
    expect(queuedText).not.toMatch(/Refresh status|live generation|live queue|IN THE MAKING/i);
    expect(container.querySelector('[data-testid="request-result"]')?.getAttribute('data-request-status')).toBe('queued');
    expect(statusCalls).toBe(0);

    await waitFor(() => container.querySelector('[data-testid="request-result-title"]')?.textContent === 'Scheduled.');
    expect(REQUEST_POLL_MS).toBe(9000);
    expect(statusCalls).toBe(1);
    expect(resultText()).toContain('Scheduled.');
    expect(container.querySelector('[data-testid="request-result-description"]')?.textContent).toBe('It will play after the current song.');
    expect(container.querySelector('[data-testid="request-result-track"]')?.textContent).toBe('Quiet Train');
    expect(container.querySelector('[data-testid="request-result"]')?.getAttribute('data-scheduled')).toBe('true');
    expect(container.querySelector('[data-testid="request-result-eta"]')?.textContent).toBe('about 25 sec');
    expect(container.querySelector('[data-testid="request-result"]')?.textContent).not.toMatch(/Refresh status|Refresh/i);

    // Terminal: no further status requests, and the form is still usable for another request.
    await flush(TEST_POLL_MS * 4);
    expect(statusCalls).toBe(1);
    expect((container.querySelector('[data-testid="request-submit"]') as HTMLButtonElement).disabled).toBe(false);
  });

  it('when scheduled further back, reports the actual queue position', async () => {
    statusQueue = [() => json(scheduledResponse(4))];
    await mount();
    await fillPrompt('Rain on a city window at 3am');
    await submit();
    await waitFor(() => container.querySelector('[data-testid="request-result"]') !== null);
    await waitFor(() => container.querySelector('[data-testid="request-result-title"]')?.textContent === 'Scheduled.');
    expect(container.querySelector('[data-testid="request-result-description"]')?.textContent).toBe("It's #4 in line for the show.");
    expect(container.querySelector('[data-testid="request-result-eta"]')?.textContent).toBe('about 25 sec');
  });

  it('keeps trying after a failed status check, shows friendly retry copy, then recovers in place', async () => {
    statusQueue = [
      () => json({ title: 'Unavailable', status: 503, code: 'MAINTENANCE_MODE' }, 503),
      () => json(scheduledResponse(1)),
    ];
    await mount();
    await fillPrompt('Something warm and hopeful for tomorrow');
    await submit();
    await waitFor(() => container.querySelector('[data-testid="request-result"]') !== null);
    await waitFor(() => container.querySelector('[data-testid="request-poll-note"]') !== null);
    expect(statusCalls).toBe(1);
    expect(container.querySelector('[data-testid="request-poll-note"]')?.textContent).toBe("We couldn't check on your song just now. Trying again in a moment.");
    expect(container.querySelector('[data-testid="request-result-title"]')?.textContent).toBe('Your song is in the studio.');
    expect(resultText()).not.toMatch(/MAINTENANCE_MODE|503|maintenance/i);
    await waitFor(() => container.querySelector('[data-testid="request-result-title"]')?.textContent === 'Scheduled.');
    expect(statusCalls).toBe(2);
    expect(container.querySelector('[data-testid="request-poll-note"]')).toBeNull();
  });

  it('shows friendly retry copy when the studio could not finish the song', async () => {
    statusQueue = [() => json({
      schema_version: 1, outcome: 'no_match', request_id: 'req-1', degraded: true, disabled_reason: 'NO_MATCH',
      message: 'Live generation did not complete. Please try again later or request something from the library.',
      track: null, queue_position: null, eta_seconds: null, scheduled_start_at_ms: null,
      request: { id: 'req-1', status: 'failed', prompt: 'x', queue_position: null, eta_seconds: null }, similar_tracks: [],
    })];
    await mount();
    await fillPrompt('A slow song for the last train home');
    await submit();
    await waitFor(() => container.querySelector('[data-testid="request-result"]') !== null);
    await waitFor(() => container.querySelector('[data-testid="request-result"]')?.getAttribute('data-failed') === 'true');
    const text = resultText();
    expect(text).toContain("That one didn't come together.");
    expect(text).toContain('Try sending it again');
    expect(text).not.toMatch(/NO_MATCH|live generation|server/i);
    expect(container.querySelector('[data-testid="request-result-title"]')?.textContent).not.toBe('No match for that one yet.');
    await flush(TEST_POLL_MS * 4);
    expect(statusCalls).toBe(1);
  });

  it('no match: uses the short friendly copy without raw reasons or server prose', async () => {
    postResponse = {
      schema_version: 1, outcome: 'no_match', request_id: 'req-none', degraded: true, disabled_reason: 'WORKER_OFFLINE',
      message: 'The live generation worker is offline; using the music library instead.',
      track: null, queue_position: null, eta_seconds: null, scheduled_start_at_ms: null, request: null, similar_tracks: [],
    };
    await mount();
    await fillPrompt('A song about something very specific');
    await submit();
    await waitFor(() => container.querySelector('[data-testid="request-result"]') !== null);
    expect(container.querySelector('[data-testid="request-result-title"]')?.textContent).toBe('No match for that one yet.');
    expect(container.querySelector('[data-testid="request-result-description"]')?.textContent).toBe('Try a mood, a genre, or an instrument — or rephrase it.');
    const text = resultText();
    expect(text).not.toMatch(/WORKER_OFFLINE|DEGRADED|worker|live generation|offline/i);
  });

  it('shows rewritten error copy for a filtered request and keeps the drawer calm', async () => {
    fetchMock.mockImplementation(async (input: RequestInfo | URL, init?: RequestInit) => {
      const url = String(input);
      if (url.endsWith('/v1/session')) return json(sessionResponse);
      if (url.endsWith('/v1/requests') && init?.method === 'POST') {
        return json({ title: 'Filtered', status: 422, detail: 'Blocked by content filter', code: 'CONTENT_FILTERED' }, 422);
      }
      return json({ title: 'Not found' }, 404);
    });
    await mount();
    await fillPrompt('something against the rules');
    await submit();
    await waitFor(() => container.querySelector('[data-testid="request-error"]') !== null);
    const error = container.querySelector('[data-testid="request-error"]')?.textContent ?? '';
    expect(error).toBe('That request was blocked by our content rules. Try different words.');
    expect(error).not.toMatch(/content filter|guest session|budget|quota|worker|CONTENT_FILTERED/i);
    expect(container.querySelector('[data-testid="request-result"]')).toBeNull();
  });
});

describe('RequestDrawer similar picks and sharing', () => {
  it('shows similar_tracks as real requestable cards after a no-match and submits the chosen track_id', async () => {
    const candidate = { id: 'cand-1', title: 'Almost Train', caption: 'A slower take', duration_sec: 90, audio_path: '/tracks/cand-1.m4a', is_ai_generated: true };
    postQueue = [
      {
        schema_version: 1, outcome: 'no_match', request_id: 'req-none', degraded: true, disabled_reason: 'NO_MATCH',
        message: 'No match.', track: null, queue_position: null, eta_seconds: null, scheduled_start_at_ms: null, request: null,
        similar_tracks: [candidate],
      },
      {
        schema_version: 1, outcome: 'library_match', request_id: 'req-cand', degraded: false, disabled_reason: null,
        message: 'Scheduled.', track: candidate, queue_position: 4, eta_seconds: 180, scheduled_start_at_ms: 1_800_000_000_000,
        request: { id: 'req-cand', status: 'scheduled', prompt: '', queue_position: 4, eta_seconds: 180 },
        similar_tracks: [],
      },
    ];
    await mount();
    await fillPrompt('A song about something very specific');
    await submit();
    await waitFor(() => container.querySelector('[data-testid="request-result"]') !== null);
    expect(container.querySelector('[data-testid="request-result-title"]')?.textContent).toBe('Nothing exact, but these are close.');
    expect(container.querySelector('[data-testid="request-result-description"]')?.textContent).toBe('Pick one of these library songs to add it to the show.');
    const similar = container.querySelector('[data-testid="similar-tracks"]') as HTMLElement;
    expect(similar).not.toBeNull();
    expect(similar.textContent).toContain('Almost Train');
    expect(similar.textContent).toContain('A slower take');
    const button = similar.querySelector<HTMLButtonElement>('[data-testid="similar-request-cand-1"]') as HTMLButtonElement;
    await act(async () => { button.click(); });
    await waitFor(() => container.querySelector('[data-testid="request-result-title"]')?.textContent === "You're in line.");
    expect(postInits).toHaveLength(2);
    expect(JSON.parse(String(postInits[1]?.body))).toEqual({ track_id: 'cand-1' });
    expect(new Headers(postInits[1]?.headers).get('Idempotency-Key')).toBeTruthy();
    expect(container.querySelector('[data-testid="request-result-eta"]')?.textContent).toBe('#4 in line · about 3 min');
    expect(container.querySelector('[data-testid="request-result-description"]')?.textContent).toBe('One of our library picks: Almost Train.');
    expect(container.querySelector('[data-testid="request-result-track"]')).toBeNull();
    expect(container.querySelector('[data-testid="similar-tracks"]')).toBeNull();
  });

  it('shares the requested track with the canonical ?track= URL and confirms', async () => {
    postResponse = {
      schema_version: 1, outcome: 'library_match', request_id: 'req-share', degraded: false, disabled_reason: null,
      message: 'Scheduled.', track, queue_position: 1, eta_seconds: 25, scheduled_start_at_ms: 1_800_000_000_000,
      request: { id: 'req-share', status: 'scheduled', prompt: 'x', queue_position: 1, eta_seconds: 25 },
      similar_tracks: [],
    };
    const share = vi.fn(async () => {});
    const descriptor = Object.getOwnPropertyDescriptor(navigator, 'share');
    Object.defineProperty(navigator, 'share', { configurable: true, writable: true, value: share });
    try {
      await mount();
      await fillPrompt('A slow warm song');
      await submit();
      await waitFor(() => container.querySelector('[data-testid="request-result"]') !== null);
      const shareButton = container.querySelector<HTMLButtonElement>('[data-testid="request-share"]') as HTMLButtonElement;
      expect(shareButton.textContent).toBe('Share');
      await act(async () => { shareButton.click(); await Promise.resolve(); });
      await waitFor(() => share.mock.calls.length > 0);
      expect(share).toHaveBeenCalledWith(expect.objectContaining({
        url: 'http://127.0.0.1:3320/?track=t1',
      }));
      await waitFor(() => container.querySelector('[data-testid="request-share-note"]')?.textContent === 'Shared.');
    } finally {
      if (descriptor) Object.defineProperty(navigator, 'share', descriptor);
      else delete (navigator as unknown as Record<string, unknown>).share;
    }
  });
});
