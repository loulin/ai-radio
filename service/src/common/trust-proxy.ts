import { isIP } from 'node:net';

export type TrustProxySetting = false | number | string[];

const TRUSTED_PROXY_KEYWORDS = new Set(['loopback', 'linklocal', 'uniquelocal']);

function isValidProxyAddress(entry: string): boolean {
  const parts = entry.split('/');
  if (parts.length > 2) return false;
  const family = isIP(parts[0]);
  if (family === 0) return false;
  if (parts.length === 1) return true;
  if (!/^\d{1,3}$/.test(parts[1])) return false;
  const prefix = Number(parts[1]);
  return prefix >= 0 && prefix <= (family === 4 ? 32 : 128);
}

/**
 * Parses the explicit TRUST_PROXY setting. Default is no trust. A bare `true`
 * is rejected because trusting every peer would let clients spoof X-Forwarded-For.
 * Accepted forms: a positive hop count, or a comma-separated IP/CIDR/keyword list.
 */
export function parseTrustProxySetting(
  raw: string | undefined = process.env.TRUST_PROXY,
): TrustProxySetting {
  const value = (raw ?? '').trim();
  if (value.length === 0 || ['false', 'off', 'no', '0'].includes(value.toLowerCase())) {
    return false;
  }
  if (/^\d+$/.test(value)) {
    const hops = Number(value);
    if (Number.isSafeInteger(hops) && hops >= 1 && hops <= 10) return hops;
    throw new Error('TRUST_PROXY hop count must be an integer between 1 and 10');
  }
  if (value.toLowerCase() === 'true') {
    throw new Error('TRUST_PROXY=true is unsafe; configure an explicit hop count or trusted proxy CIDRs');
  }
  const entries = value
    .split(',')
    .map((entry) => entry.trim())
    .filter((entry) => entry.length > 0);
  if (entries.length === 0) return false;
  for (const entry of entries) {
    const lowered = entry.toLowerCase();
    if (TRUSTED_PROXY_KEYWORDS.has(lowered)) continue;
    if (!isValidProxyAddress(entry)) {
      throw new Error(
        'TRUST_PROXY entries must be a hop count, IP/CIDR, or loopback/linklocal/uniquelocal',
      );
    }
  }
  return entries;
}
