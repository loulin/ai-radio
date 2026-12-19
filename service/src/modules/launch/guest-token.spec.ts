import {
  GUEST_TOKEN_COOKIE,
  GUEST_TOKEN_TTL_SEC,
  buildSessionCookie,
  createGuestToken,
  extractGuestToken,
  hashClientIp,
  normalizeClientIp,
  parseCookieHeader,
  signGuestToken,
  utcDayKey,
  verifyGuestToken,
  type GuestTokenPayload,
} from './guest-token';

const SECRET = 'unit-test-secret';
const NOW_MS = 1_766_113_902_000;

describe('guest tokens', () => {
  it('signs and verifies a 30-day token', () => {
    const created = createGuestToken({ secret: SECRET, nowMs: NOW_MS });
    expect(created.expiresAtSec - created.issuedAtSec).toBe(GUEST_TOKEN_TTL_SEC);
    const verified = verifyGuestToken(created.token, SECRET, NOW_MS + 1000);
    expect(verified.valid).toBe(true);
    if (verified.valid) {
      expect(verified.payload.sub).toBe(created.tokenId);
      expect(verified.payload.exp).toBe(created.expiresAtSec);
    }
  });

  it('rejects a tampered payload or signature', () => {
    const created = createGuestToken({ secret: SECRET, nowMs: NOW_MS });
    const [payloadPart, sigPart] = created.token.split('.');
    const forged: GuestTokenPayload = {
      v: 1,
      sub: payloadPart,
      iat: created.issuedAtSec,
      exp: created.expiresAtSec + 99999,
    };
    const forgedToken = `${Buffer.from(JSON.stringify(forged)).toString('base64url')}.${sigPart}`;
    expect(verifyGuestToken(forgedToken, SECRET, NOW_MS)).toEqual({
      valid: false,
      code: 'INVALID_GUEST_TOKEN',
    });
    const flippedSig = `${payloadPart}.${sigPart.slice(0, -1)}A`;
    expect(verifyGuestToken(flippedSig, SECRET, NOW_MS)).toEqual({
      valid: false,
      code: 'INVALID_GUEST_TOKEN',
    });
    expect(verifyGuestToken(created.token, 'wrong-secret', NOW_MS)).toEqual({
      valid: false,
      code: 'INVALID_GUEST_TOKEN',
    });
    expect(verifyGuestToken('not-a-token', SECRET, NOW_MS).valid).toBe(false);
  });

  it('reports expired tokens distinctly', () => {
    const created = createGuestToken({ secret: SECRET, nowMs: NOW_MS });
    const verified = verifyGuestToken(created.token, SECRET, NOW_MS + GUEST_TOKEN_TTL_SEC * 1000 + 1000);
    expect(verified).toEqual({ valid: false, code: 'GUEST_TOKEN_EXPIRED' });
  });

  it('rejects payloads with bad shape or excessive lifetime', () => {
    const iat = Math.floor(NOW_MS / 1000);
    const base: GuestTokenPayload = { v: 1, sub: '3f7679b7-2364-4f60-9c64-4a5e8e5e9a1e', iat, exp: iat + 60 };
    expect(verifyGuestToken(signGuestToken(base, SECRET), SECRET, NOW_MS).valid).toBe(true);
    const tooLong = { ...base, exp: iat + GUEST_TOKEN_TTL_SEC + 3600 };
    expect(verifyGuestToken(signGuestToken(tooLong, SECRET), SECRET, NOW_MS).valid).toBe(false);
    const badSub = { ...base, sub: 'not-a-uuid' };
    expect(verifyGuestToken(signGuestToken(badSub, SECRET), SECRET, NOW_MS).valid).toBe(false);
  });

  it('extracts bearer first and cookie fallback', () => {
    const token = createGuestToken({ secret: SECRET, nowMs: NOW_MS }).token;
    expect(extractGuestToken({ authorization: `Bearer ${token}` })).toEqual({ token, source: 'bearer' });
    expect(extractGuestToken({ cookie: `theme=dark; ${GUEST_TOKEN_COOKIE}=${token}; x=1` })).toEqual({
      token,
      source: 'cookie',
    });
    expect(extractGuestToken({})).toEqual({ token: null, source: null });
    expect(parseCookieHeader('a=1; ai_radio_guest=abc%2Edef', 'ai_radio_guest')).toBe('abc.def');
  });

  it('builds the session cookie with security attributes', () => {
    const plain = buildSessionCookie('tok', { secure: false });
    expect(plain).toContain('ai_radio_guest=tok');
    expect(plain).toContain('HttpOnly');
    expect(plain).toContain('SameSite=Lax');
    expect(plain).toContain('Path=/');
    expect(plain).toContain('Max-Age=2592000');
    expect(plain).not.toContain('Secure');
    expect(buildSessionCookie('tok', { secure: true })).toContain('; Secure');
  });

  it('hashes client IPs with a daily per-scope key and never stores the raw IP', () => {
    const ip = '203.0.113.9';
    const day = utcDayKey(NOW_MS);
    const hash = hashClientIp(ip, SECRET, day, 'request');
    expect(hash).toMatch(/^[0-9a-f]{64}$/);
    expect(hash).not.toContain(ip);
    expect(hash).toBe(hashClientIp('::ffff:203.0.113.9', SECRET, day, 'request'));
    expect(hash).not.toBe(hashClientIp(ip, SECRET, day, 'session'));
    expect(hash).not.toBe(hashClientIp(ip, SECRET, utcDayKey(NOW_MS + 86400_000), 'request'));
    expect(normalizeClientIp('::FFFF:203.0.113.9')).toBe('203.0.113.9');
    expect(normalizeClientIp('')).toBe('unknown');
  });
});
