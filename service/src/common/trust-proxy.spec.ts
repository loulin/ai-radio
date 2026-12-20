import { parseTrustProxySetting } from './trust-proxy';

describe('TRUST_PROXY parsing', () => {
  it('defaults to not trusting forwarded headers', () => {
    expect(parseTrustProxySetting(undefined)).toBe(false);
    expect(parseTrustProxySetting('')).toBe(false);
    expect(parseTrustProxySetting(' false ')).toBe(false);
    expect(parseTrustProxySetting('0')).toBe(false);
  });

  it('accepts explicit hops or trusted proxy addresses', () => {
    expect(parseTrustProxySetting('1')).toBe(1);
    expect(parseTrustProxySetting('2')).toBe(2);
    expect(parseTrustProxySetting('127.0.0.1,10.0.0.0/8,::1')).toEqual([
      '127.0.0.1',
      '10.0.0.0/8',
      '::1',
    ]);
    expect(parseTrustProxySetting('loopback,uniquelocal')).toEqual(['loopback', 'uniquelocal']);
  });

  it('rejects unsafe trust-all and malformed values', () => {
    expect(() => parseTrustProxySetting('true')).toThrow(/unsafe/);
    expect(() => parseTrustProxySetting('0.5')).toThrow(/entries/);
    expect(() => parseTrustProxySetting('999.1.1.1')).toThrow(/entries/);
    expect(() => parseTrustProxySetting('10.0.0.0/33')).toThrow(/entries/);
    expect(() => parseTrustProxySetting('11')).toThrow(/hop count/);
    expect(() => parseTrustProxySetting('*')).toThrow(/entries/);
    expect(() => parseTrustProxySetting('proxy.internal')).toThrow(/entries/);
  });
});
