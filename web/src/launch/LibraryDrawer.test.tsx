import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { LibraryDrawer } from './LibraryDrawer';
import { FAVOURITES_STORAGE_KEY, RECENT_STORAGE_KEY, useLocalLibrary } from './localLibrary';
import { GuestSession } from './session';

(globalThis as unknown as { IS_REACT_ACT_ENVIRONMENT: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const sessionResponse = { schema_version: 1, token_id: 'tid-1', expires_at: '2027-01-18T00:00:00Z' };

const libraryItems = [
  { id: 'track-a', track_no: 11, title: 'Quiet Train', caption: 'A slow song', duration_sec: 120, tags: ['night'], language: 'en', vocal_style: 'Warm female vocal', lyrics: null, play_count: 1, is_pinned: false, audio_path: '/tracks/track-a.m4a', is_ai_generated: true },
  { id: 'track-b', track_no: 12, title: 'Night Bus', caption: 'Soft keys', duration_sec: 95, tags: [], language: 'en', vocal_style: 'instrumental', lyrics: null, play_count: 0, is_pinned: false, audio_path: '/tracks/track-b.m4a', is_ai_generated: true },
];

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json' } });
}

function storedTrack(id: string, title: string): Record<string, unknown> {
  return { id, title, caption: `Caption for ${title}`, duration_sec: 100, audio_path: `/tracks/${id}.m4a`, track_no: 3, vocal_style: null, is_ai_generated: true };
}

function matchResponse(trackId: string, title = 'Quiet Train', position = 3, eta = 120): Record<string, unknown> {
  return {
    schema_version: 1,
    outcome: 'library_match',
    request_id: 'req-1',
    degraded: false,
    disabled_reason: null,
    message: 'Scheduled from the library.',
    track: { id: trackId, title, caption: 'A slow song', duration_sec: 120, audio_path: `/tracks/${trackId}.m4a`, is_ai_generated: true },
    queue_position: position,
    eta_seconds: eta,
    scheduled_start_at_ms: 1_800_000_000_000,
    request: { id: 'req-1', status: 'scheduled', prompt: '', queue_position: position, eta_seconds: eta },
    similar_tracks: [],
  };
}

interface DrawerHarnessProps {
  onReport: (target: { trackId?: string; title: string }) => void;
  onClose?: () => void;
  reportEnabled?: boolean;
  requestEnabled?: boolean;
}

let container: HTMLDivElement;
let root: Root | null = null;
let fetchMock: ReturnType<typeof vi.fn>;
let session: GuestSession;
let libraryResponse: { items: unknown[]; total: number };
let postResponse: Record<string, unknown>;
let postStatus: number;
let pendingPost: (() => Promise<Response>) | null;
let postCalls: Array<{ url: string; init: RequestInit | undefined }>;
let onReport: ReturnType<typeof vi.fn>;
let onApiError: ReturnType<typeof vi.fn>;
let onCloseSpy: ReturnType<typeof vi.fn>;

function DrawerHarness({ onReport: report, onClose, reportEnabled = true, requestEnabled = true }: DrawerHarnessProps) {
  const localLibrary = useLocalLibrary();
  return (
    <LibraryDrawer
      apiOrigin="http://127.0.0.1:3300"
      reportEnabled={reportEnabled}
      requestEnabled={requestEnabled}
      session={session}
      localLibrary={localLibrary}
      onClose={onClose ?? (onCloseSpy as unknown as () => void)}
      onReport={report}
      onApiError={onApiError as unknown as () => void}
    />
  );
}

async function flush(ms = 4): Promise<void> {
  await act(async () => { await new Promise((resolve) => setTimeout(resolve, ms)); });
}

async function waitFor(condition: () => boolean, tries = 100): Promise<void> {
  for (let i = 0; i < tries; i += 1) {
    if (condition()) return;
    await flush(3);
  }
  throw new Error('waitFor timed out');
}

async function mount(reportEnabled = true): Promise<void> {
  await act(async () => {
    root?.render(<DrawerHarness onReport={onReport as unknown as (target: { trackId?: string; title: string }) => void} reportEnabled={reportEnabled} />);
  });
  await flush(4);
}

beforeEach(() => {
  libraryResponse = { items: libraryItems, total: libraryItems.length };
  postResponse = matchResponse('track-a');
  postStatus = 200;
  pendingPost = null;
  postCalls = [];
  onReport = vi.fn();
  onApiError = vi.fn();
  onCloseSpy = vi.fn();
  fetchMock = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = String(input);
    if (url.endsWith('/v1/session')) return json(sessionResponse);
    if (url.includes('/v1/library')) return json(libraryResponse);
    if (url.endsWith('/v1/requests') && init?.method === 'POST') {
      postCalls.push({ url, init });
      if (pendingPost) return pendingPost();
      return json(postResponse, postStatus);
    }
    return json({ title: 'Not Found', status: 404 }, 404);
  });
  vi.stubGlobal('fetch', fetchMock);
  session = new GuestSession({ apiOrigin: 'http://127.0.0.1:3300', fetchImpl: fetchMock as unknown as typeof fetch });
  window.localStorage.clear();
  document.body.innerHTML = '<div id="app"></div>';
  container = document.getElementById('app') as HTMLDivElement;
  root = createRoot(container);
});

afterEach(async () => {
  await act(async () => { root?.unmount(); });
  root = null;
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('LibraryDrawer interactive rows', () => {
  it('keeps Request as the row primary action and puts Report inside the overflow menu', async () => {
    await mount();
    await waitFor(() => container.querySelectorAll('[data-testid="library-item"]').length === 2);
    const drawer = container.querySelector('[data-testid="library-drawer"]') as HTMLElement;
    expect(drawer.textContent).toContain('Every song here is made with AI. Likes and recent plays stay on this device.');
    expect(drawer.textContent).not.toContain('Report');
    expect(container.querySelector('[data-testid="library-report-track-a"]')).toBeNull();
    expect(container.querySelector('[data-testid="library-request-track-a"]')?.textContent).toBe('Request');
    expect(container.querySelector('[data-testid="library-request-track-b"]')?.textContent).toBe('Request');
    expect(container.querySelector('[data-testid="library-list"]')?.getAttribute('aria-label')).toBe('Library tracks');

    const more = container.querySelector<HTMLButtonElement>('[data-testid="library-more-track-a"]') as HTMLButtonElement;
    expect(more.getAttribute('aria-haspopup')).toBe('menu');
    await act(async () => { more.click(); });
    const report = container.querySelector<HTMLButtonElement>('[data-testid="library-report-track-a"]') as HTMLButtonElement;
    expect(report).not.toBeNull();
    expect(report.textContent).toContain('Report');
    expect(container.querySelector('[data-testid="library-report-track-b"]')).toBeNull();
    expect(postCalls).toHaveLength(0);
    // Escape closes only the row overflow menu, leaving the library drawer open.
    await act(async () => { document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); });
    expect(container.querySelector('[data-testid="library-report-track-a"]')).toBeNull();
    expect(container.querySelector('[data-testid="library-drawer"]')).not.toBeNull();
    expect(onCloseSpy).not.toHaveBeenCalled();
    await act(async () => { more.click(); });
    const reopened = container.querySelector<HTMLButtonElement>('[data-testid="library-report-track-a"]') as HTMLButtonElement;
    await act(async () => { reopened.click(); });
    expect(onReport).toHaveBeenCalledWith({ trackId: 'track-a', title: 'Quiet Train' });
    expect(container.querySelector('[data-testid="library-report-track-a"]')).toBeNull();
  });

  it('requests a track by track_id, blocks double submits while busy and shows real queue position and ETA', async () => {
    let release: (() => void) | null = null;
    const gate = new Promise<void>((resolve) => { release = resolve; });
    pendingPost = async () => { await gate; return json(matchResponse('track-a', 'Quiet Train', 3, 120)); };
    await mount();
    await waitFor(() => container.querySelector('[data-testid="library-request-track-a"]') !== null);
    const button = container.querySelector<HTMLButtonElement>('[data-testid="library-request-track-a"]') as HTMLButtonElement;
    await act(async () => { button.click(); });
    await flush(2);
    expect(postCalls).toHaveLength(1);
    expect(button.disabled).toBe(true);
    expect(button.textContent).toBe('Requesting…');
    expect(button.getAttribute('aria-busy')).toBe('true');
    await act(async () => { button.click(); });
    await flush(2);
    expect(postCalls).toHaveLength(1);

    await act(async () => { release?.(); await new Promise((resolve) => setTimeout(resolve, 4)); });
    await waitFor(() => container.querySelector('[data-testid="library-request-result-track-a"]') !== null);
    expect(button.disabled).toBe(false);
    expect(button.textContent).toBe('Request');
    const first = postCalls[0];
    expect(first.url).toBe('http://127.0.0.1:3300/v1/requests');
    expect(first.init?.method).toBe('POST');
    expect(first.init?.credentials).toBe('include');
    expect(JSON.parse(String(first.init?.body))).toEqual({ track_id: 'track-a' });
    const headers = new Headers(first.init?.headers);
    expect(headers.get('Idempotency-Key')).toBeTruthy();
    expect(headers.get('X-Radio-Client')).toBe('web');
    const feedback = container.querySelector('[data-testid="library-request-result-track-a"]') as HTMLElement;
    expect(feedback.getAttribute('data-outcome')).toBe('library_match');
    expect(feedback.getAttribute('data-queue-position')).toBe('3');
    expect(feedback.getAttribute('data-eta-seconds')).toBe('120');
    expect(feedback.textContent).toContain("You're in line.");
    expect(feedback.textContent).toContain('#3 in line · about 2 min');
    expect(feedback.textContent).toContain('Quiet Train');
    expect(fetchMock.mock.calls.some(([input]) => String(input).endsWith('/v1/session'))).toBe(true);
  });

  it('shows friendly copy for TRACK_NOT_FOUND without raw codes and reuses the idempotency key on retry', async () => {
    postStatus = 404;
    postResponse = { title: 'Not Found', status: 404, code: 'TRACK_NOT_FOUND', detail: 'Track not found' };
    await mount();
    await waitFor(() => container.querySelector('[data-testid="library-request-track-a"]') !== null);
    const button = container.querySelector<HTMLButtonElement>('[data-testid="library-request-track-a"]') as HTMLButtonElement;
    await act(async () => { button.click(); });
    await waitFor(() => container.querySelector('[data-testid="library-request-error-track-a"]') !== null);
    const error = container.querySelector('[data-testid="library-request-error-track-a"]')?.textContent ?? '';
    expect(error).toBe("That track isn't available right now. Please pick another one.");
    expect(error).not.toMatch(/TRACK_NOT_FOUND|404|Not Found/i);
    expect(button.disabled).toBe(false);
    await act(async () => { button.click(); });
    await waitFor(() => postCalls.length === 2);
    const firstKey = new Headers(postCalls[0].init?.headers).get('Idempotency-Key');
    const secondKey = new Headers(postCalls[1].init?.headers).get('Idempotency-Key');
    expect(secondKey).toBe(firstKey);
  });

  it('shows Liked and Recent lists from local storage with tabs, arrow keys, heart and request actions', async () => {
    window.localStorage.setItem(FAVOURITES_STORAGE_KEY, JSON.stringify({ schema_version: 1, items: [storedTrack('fav-1', 'Liked Song')] }));
    window.localStorage.setItem(RECENT_STORAGE_KEY, JSON.stringify({ schema_version: 1, items: [storedTrack('recent-1', 'Recent Song'), storedTrack('recent-2', 'Older Song')] }));
    await mount();
    await waitFor(() => container.querySelectorAll('[data-testid="library-item"]').length === 2);
    const browseTab = container.querySelector<HTMLButtonElement>('[data-testid="library-tab-browse"]') as HTMLButtonElement;
    const likedTab = container.querySelector<HTMLButtonElement>('[data-testid="library-tab-liked"]') as HTMLButtonElement;
    expect(browseTab.getAttribute('role')).toBe('tab');
    expect(browseTab.getAttribute('aria-selected')).toBe('true');
    expect(likedTab.textContent).toContain('1');
    await act(async () => { likedTab.click(); });
    expect(container.querySelector('[data-testid="browse-panel"]')).toBeNull();
    const likedPanel = container.querySelector('[data-testid="liked-panel"]') as HTMLElement;
    expect(likedPanel.textContent).toContain('Liked songs are saved on this device only.');
    const likedList = container.querySelector('[data-testid="liked-list"]') as HTMLElement;
    expect(likedList.getAttribute('aria-label')).toBe('Liked tracks on this device');
    expect(likedList.querySelectorAll('[data-testid="liked-item"]')).toHaveLength(1);
    expect(likedList.textContent).toContain('Liked Song');
    expect(likedList.querySelector('[data-testid="liked-request-fav-1"]')?.textContent).toBe('Request');
    expect(likedList.textContent).not.toContain('Report');

    // ArrowRight moves focus/selection to the next tab (Recent).
    await act(async () => { likedTab.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true })); });
    const recentPanel = container.querySelector('[data-testid="recent-panel"]') as HTMLElement;
    expect(recentPanel).not.toBeNull();
    expect(recentPanel.textContent).toContain('Recently played is kept on this device only, up to the last 20 songs.');
    const recentItems = Array.from(recentPanel.querySelectorAll('[data-testid="recent-item"]'));
    expect(recentItems.map((item) => item.getAttribute('data-track-id'))).toEqual(['recent-1', 'recent-2']);
    expect(recentPanel.querySelector('[data-testid="recent-list"]')?.getAttribute('aria-label')).toBe('Recently played on this device');

    // Liking a recent row updates the local store and the Liked count.
    const like = recentPanel.querySelector<HTMLButtonElement>('[data-testid="recent-like-recent-2"]') as HTMLButtonElement;
    expect(like.getAttribute('aria-pressed')).toBe('false');
    await act(async () => { like.click(); });
    await flush(2);
    expect(like.getAttribute('aria-pressed')).toBe('true');
    const stored = JSON.parse(window.localStorage.getItem(FAVOURITES_STORAGE_KEY) ?? 'null') as { items?: Array<{ id: string }> };
    expect(stored.items?.map((item) => item.id)).toEqual(['recent-2', 'fav-1']);
    expect(container.querySelector('[data-testid="library-tab-liked"]')?.textContent).toContain('2');
  });

  it('shows local empty states for Liked and Recent and can return to Browse', async () => {
    await mount();
    await waitFor(() => container.querySelectorAll('[data-testid="library-item"]').length === 2);
    await act(async () => { (container.querySelector('[data-testid="library-tab-liked"]') as HTMLButtonElement).click(); });
    expect(container.querySelector('[data-testid="liked-empty"]')?.textContent).toContain('No liked songs yet.');
    await act(async () => { (container.querySelector('[data-testid="library-tab-recent"]') as HTMLButtonElement).click(); });
    expect(container.querySelector('[data-testid="recent-empty"]')?.textContent).toContain('Nothing played yet.');
    const browseButton = container.querySelector('[data-testid="recent-empty"] button') as HTMLButtonElement;
    await act(async () => { browseButton.click(); });
    expect(container.querySelector('[data-testid="browse-panel"]')).not.toBeNull();
  });

  it('disables every row Request when text_song_request is switched off', async () => {
    await act(async () => {
      root?.render(<DrawerHarness onReport={onReport as unknown as (target: { trackId?: string; title: string }) => void} requestEnabled={false} />);
    });
    await flush(4);
    await waitFor(() => container.querySelectorAll('[data-testid="library-item"]').length === 2);
    for (const id of ['track-a', 'track-b']) {
      const button = container.querySelector<HTMLButtonElement>(`[data-testid="library-request-${id}"]`) as HTMLButtonElement;
      expect(button.disabled).toBe(true);
      await act(async () => { button.click(); });
    }
    expect(postCalls).toHaveLength(0);
  });
});
