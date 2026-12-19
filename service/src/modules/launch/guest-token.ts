import crypto from 'node:crypto';

export const GUEST_TOKEN_COOKIE = 'ai_radio_guest';
export const GUEST_TOKEN_TTL_SEC = 30 * 24 * 60 * 60;

export interface GuestTokenPayload {
  v: 1;
  sub: string;
  iat: number;
  exp: number;
}

export type GuestTokenFailureCode = 'INVALID_GUEST_TOKEN' | 'GUEST_TOKEN_EXPIRED';

export type GuestTokenVerification =
  | { valid: true; payload: GuestTokenPayload }
  | { valid: false; code: GuestTokenFailureCode };

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function isValidUuid(value: unknown): value is string {
  return typeof value === 'string' && UUID_RE.test(value);
}

export function getGuestTokenSecret(): string {
  return (process.env.GUEST_TOKEN_SECRET ?? '').trim() || 'ai-radio-local-guest-token-dev-secret';
}

function signPayload(encodedPayload: string, secret: string): string {
  return crypto.createHmac('sha256', secret).update(encodedPayload).digest('base64url');
}

export function signGuestToken(payload: GuestTokenPayload, secret: string): string {
  const encodedPayload = Buffer.from(JSON.stringify(payload), 'utf8').toString('base64url');
  const signature = signPayload(encodedPayload, secret);
  return `${encodedPayload}.${signature}`;
}

export function createGuestToken(params: {
  secret: string;
  nowMs?: number;
  ttlSec?: number;
  sub?: string;
}): { token: string; tokenId: string; issuedAtSec: number; expiresAtSec: number; expiresAt: string } {
  const nowMs = params.nowMs ?? Date.now();
  const iat = Math.floor(nowMs / 1000);
  const exp = iat + (params.ttlSec ?? GUEST_TOKEN_TTL_SEC);
  const sub = params.sub ?? crypto.randomUUID();
  const payload: GuestTokenPayload = { v: 1, sub, iat, exp };
  return {
    token: signGuestToken(payload, params.secret),
    tokenId: sub,
    issuedAtSec: iat,
    expiresAtSec: exp,
    expiresAt: new Date(exp * 1000).toISOString(),
  };
}

export function verifyGuestToken(token: string, secret: string, nowMs: number = Date.now()): GuestTokenVerification {
  if (typeof token !== 'string' || token.length < 10 || token.length > 4096) {
    return { valid: false, code: 'INVALID_GUEST_TOKEN' };
  }
  const parts = token.split('.');
  if (parts.length !== 2 || !parts[0] || !parts[1]) {
    return { valid: false, code: 'INVALID_GUEST_TOKEN' };
  }
  const [encodedPayload, providedSignature] = parts;
  const expectedSignature = signPayload(encodedPayload, secret);
  const providedBuf = Buffer.from(providedSignature, 'utf8');
  const expectedBuf = Buffer.from(expectedSignature, 'utf8');
  if (providedBuf.length !== expectedBuf.length || !crypto.timingSafeEqual(providedBuf, expectedBuf)) {
    return { valid: false, code: 'INVALID_GUEST_TOKEN' };
  }

  let payloadRaw: unknown;
  try {
    payloadRaw = JSON.parse(Buffer.from(encodedPayload, 'base64url').toString('utf8'));
  } catch {
    return { valid: false, code: 'INVALID_GUEST_TOKEN' };
  }
  if (typeof payloadRaw !== 'object' || payloadRaw === null || Array.isArray(payloadRaw)) {
    return { valid: false, code: 'INVALID_GUEST_TOKEN' };
  }
  const p = payloadRaw as Record<string, unknown>;
  if (
    p.v !== 1 ||
    !isValidUuid(p.sub) ||
    typeof p.iat !== 'number' ||
    !Number.isInteger(p.iat) ||
    typeof p.exp !== 'number' ||
    !Number.isInteger(p.exp) ||
    p.exp <= p.iat ||
    p.exp - p.iat > GUEST_TOKEN_TTL_SEC + 60
  ) {
    return { valid: false, code: 'INVALID_GUEST_TOKEN' };
  }
  const nowSec = Math.floor(nowMs / 1000);
  if (p.exp <= nowSec) {
    return { valid: false, code: 'GUEST_TOKEN_EXPIRED' };
  }
  return { valid: true, payload: { v: 1, sub: p.sub, iat: p.iat, exp: p.exp } };
}

export interface GuestTokenExtraction {
  token: string | null;
  source: 'bearer' | 'cookie' | null;
}

export function extractBearerToken(authorizationHeader: string | undefined): string | null {
  if (!authorizationHeader) return null;
  const match = /^Bearer\s+(.+)$/i.exec(authorizationHeader.trim());
  if (!match) return null;
  const token = match[1].trim();
  return token.length > 0 ? token : null;
}

export function parseCookieHeader(cookieHeader: string | undefined, name: string): string | null {
  if (!cookieHeader) return null;
  for (const part of cookieHeader.split(';')) {
    const idx = part.indexOf('=');
    if (idx < 0) continue;
    const key = part.slice(0, idx).trim();
    if (key !== name) continue;
    const raw = part.slice(idx + 1).trim();
    if (!raw) return null;
    try {
      return decodeURIComponent(raw);
    } catch {
      return raw;
    }
  }
  return null;
}

export function extractGuestToken(params: {
  authorization?: string;
  cookie?: string;
}): GuestTokenExtraction {
  const bearer = extractBearerToken(params.authorization);
  if (bearer) return { token: bearer, source: 'bearer' };
  const cookieToken = parseCookieHeader(params.cookie, GUEST_TOKEN_COOKIE);
  if (cookieToken) return { token: cookieToken, source: 'cookie' };
  return { token: null, source: null };
}

export function buildSessionCookie(token: string, options: { secure: boolean; maxAgeSec?: number }): string {
  const maxAge = options.maxAgeSec ?? GUEST_TOKEN_TTL_SEC;
  const parts = [
    `${GUEST_TOKEN_COOKIE}=${token}`,
    'HttpOnly',
    'SameSite=Lax',
    'Path=/',
    `Max-Age=${maxAge}`,
  ];
  if (options.secure) parts.push('Secure');
  return parts.join('; ');
}

export function isSecureRequest(params: { encrypted?: boolean; forwardedProto?: string }): boolean {
  if (params.encrypted === true) return true;
  const proto = (params.forwardedProto ?? '').split(',')[0]?.trim().toLowerCase();
  return proto === 'https';
}

export function utcDayKey(nowMs: number = Date.now()): string {
  return new Date(nowMs).toISOString().slice(0, 10);
}

export function normalizeClientIp(ip: string | undefined | null): string {
  let value = (ip ?? '').trim().toLowerCase();
  if (!value) return 'unknown';
  if (value.startsWith('::ffff:')) value = value.slice(7);
  // Strip IPv6 zone identifiers and surrounding brackets if present.
  const zone = value.indexOf('%');
  if (zone >= 0) value = value.slice(0, zone);
  if (value.startsWith('[') && value.endsWith(']')) value = value.slice(1, -1);
  return value || 'unknown';
}

/**
 * Daily-keyed HMAC of the client IP. Raw IPs are never persisted; the daily
 * key limits linkability of the stored subject across days.
 */
export function hashClientIp(ip: string, secret: string, day: string, scope: string): string {
  const dailyKey = crypto.createHmac('sha256', secret).update(`ai-radio-ip-daily:${scope}:${day}`).digest();
  return crypto.createHmac('sha256', dailyKey).update(normalizeClientIp(ip)).digest('hex');
}
