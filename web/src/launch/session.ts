/* Anonymous guest session: POST /v1/session with HttpOnly cookie, never a persisted token. */

import { ApiError, apiErrorFromResult, httpJson, isRecord } from './api';

export interface GuestSessionInfo {
  tokenId: string | null;
  expiresAt: string | null;
}

export type SessionState = 'idle' | 'pending' | 'ready' | 'error';

export const SESSION_TIMEOUT_MS = 6000;

/**
 * Web uses the HttpOnly cookie set by the server. The JSON response for
 * X-Radio-Client: web carries no token, and this module never persists or
 * reads a token. It only de-duplicates concurrent session creation.
 */
export async function requestGuestSession(
  apiOrigin: string,
  fetchImpl: typeof fetch = fetch,
  timeoutMs = SESSION_TIMEOUT_MS,
): Promise<GuestSessionInfo> {
  const result = await httpJson(
    fetchImpl,
    `${apiOrigin.replace(/\/+$/, '')}/v1/session`,
    {
      method: 'POST',
      credentials: 'include',
      cache: 'no-store',
      headers: { 'Content-Type': 'application/json', 'X-Radio-Client': 'web' },
      body: '{}',
    },
    timeoutMs,
  );
  if (!result.ok) throw apiErrorFromResult(result);
  const data = isRecord(result.data) ? result.data : {};
  return {
    tokenId: typeof data.token_id === 'string' ? data.token_id : null,
    expiresAt: typeof data.expires_at === 'string' ? data.expires_at : null,
  };
}

/**
 * In-memory session coordinator. The server cookie is the only credential;
 * no token is written to localStorage/sessionStorage.
 */
export class GuestSession {
  private readonly apiOrigin: string;
  private readonly fetchImpl: typeof fetch;
  private inflight: Promise<GuestSessionInfo> | null = null;
  private state: SessionState = 'idle';
  private error: ApiError | null = null;

  constructor(options: { apiOrigin: string; fetchImpl?: typeof fetch }) {
    this.apiOrigin = options.apiOrigin;
    this.fetchImpl = options.fetchImpl ?? fetch;
  }

  get status(): SessionState {
    return this.state;
  }

  get lastError(): ApiError | null {
    return this.error;
  }

  /** Establish the guest cookie if we do not have one yet. Concurrent calls share one request. */
  async ensure(): Promise<GuestSessionInfo> {
    if (this.state === 'ready' && this.inflight === null) {
      return Promise.resolve({ tokenId: null, expiresAt: null });
    }
    if (this.inflight) return this.inflight;
    this.state = 'pending';
    this.inflight = requestGuestSession(this.apiOrigin, this.fetchImpl)
      .then((info) => {
        this.state = 'ready';
        this.error = null;
        return info;
      })
      .catch((error: unknown) => {
        this.state = 'error';
        this.error = error instanceof ApiError ? error : new ApiError('Could not open a guest session.', { kind: 'network' });
        throw this.error;
      })
      .finally(() => {
        this.inflight = null;
      });
    return this.inflight;
  }

  /** Force a fresh session attempt after a 401 (e.g. expired cookie). */
  invalidate(): void {
    this.state = 'idle';
    this.error = null;
  }
}

/**
 * Run one guest-authenticated request, creating the session lazily and retrying
 * once with a fresh session after a 401. Callers keep their own request logic.
 */
export async function withGuestSession<T>(session: GuestSession, run: () => Promise<T>): Promise<T> {
  // When the cookie is already present, start the request synchronously inside the caller's gesture.
  if (session.status !== 'ready') await session.ensure();
  try {
    return await run();
  } catch (error) {
    if (error instanceof ApiError && error.status === 401) {
      session.invalidate();
      await session.ensure();
      return run();
    }
    throw error;
  }
}
