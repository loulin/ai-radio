import { beforeEach, describe, expect, it } from 'vitest';
import { ApiError } from './api';
import { GuestSession, requestGuestSession } from './session';

function jsonResponse(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json' } });
}

describe('guest session', () => {
  beforeEach(() => {
    window.localStorage.clear();
  });

  it('posts with credentials include and the web client header, without persisting a token', async () => {
    let captured: { url: string; init: RequestInit | undefined } | undefined;
    const fetchImpl = (async (input: RequestInfo | URL, init?: RequestInit) => {
      captured = { url: String(input), init };
      return jsonResponse({ schema_version: 1, token_id: 'tid-1', expires_at: '2027-01-18T00:00:00Z' });
    }) as typeof fetch;

    const info = await requestGuestSession('http://127.0.0.1:3300/', fetchImpl);
    expect(info.tokenId).toBe('tid-1');
    expect(captured?.url).toBe('http://127.0.0.1:3300/v1/session');
    expect(captured?.init?.method).toBe('POST');
    expect(captured?.init?.credentials).toBe('include');
    const headers = new Headers(captured?.init?.headers);
    expect(headers.get('X-Radio-Client')).toBe('web');
    expect(window.localStorage.length).toBe(0);
    expect(window.localStorage.getItem('ai-radio.guest')).toBeNull();
  });

  it('deduplicates concurrent ensure() calls and reuses the session', async () => {
    let calls = 0;
    const fetchImpl = (async () => {
      calls += 1;
      await new Promise((resolve) => setTimeout(resolve, 5));
      return jsonResponse({ schema_version: 1, token_id: 'tid-1', expires_at: '2027-01-18T00:00:00Z' });
    }) as typeof fetch;
    const session = new GuestSession({ apiOrigin: 'http://127.0.0.1:3300', fetchImpl });
    const [a, b] = await Promise.all([session.ensure(), session.ensure()]);
    expect(a).toEqual(b);
    expect(calls).toBe(1);
    expect(session.status).toBe('ready');
    await session.ensure();
    expect(calls).toBe(1);

    session.invalidate();
    await session.ensure();
    expect(calls).toBe(2);
  });

  it('surfaces a ProblemDetails failure and can retry after invalidate', async () => {
    let fail = true;
    const fetchImpl = (async () => {
      if (fail) return jsonResponse({ title: 'Too many', status: 429, code: 'SESSION_RATE_LIMITED' }, 429);
      return jsonResponse({ schema_version: 1, token_id: 'tid-2', expires_at: '2027-01-18T00:00:00Z' });
    }) as typeof fetch;
    const session = new GuestSession({ apiOrigin: 'http://127.0.0.1:3300', fetchImpl });
    await expect(session.ensure()).rejects.toBeInstanceOf(ApiError);
    expect(session.status).toBe('error');
    expect(session.lastError?.code).toBe('SESSION_RATE_LIMITED');

    fail = false;
    session.invalidate();
    await expect(session.ensure()).resolves.toMatchObject({ tokenId: 'tid-2' });
    expect(session.status).toBe('ready');
  });
});
