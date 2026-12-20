import {
  DEV_GUEST_TOKEN_SECRET,
  DEV_INTERNAL_TOKEN,
  assertRuntimeSecrets,
  resolveGuestTokenSecret,
  resolveInternalToken,
} from './runtime-secrets';

const STRONG = 'prod-value-that-is-long-enough-1234567890abcdef';

describe('runtime secret fail-fast', () => {
  it('keeps explicit development defaults only outside production', () => {
    expect(resolveGuestTokenSecret({})).toBe(DEV_GUEST_TOKEN_SECRET);
    expect(resolveInternalToken({ NODE_ENV: 'test' })).toBe(DEV_INTERNAL_TOKEN);
    expect(resolveInternalToken({ NODE_ENV: 'development', INTERNAL_TOKEN: DEV_INTERNAL_TOKEN })).toBe(
      DEV_INTERNAL_TOKEN,
    );
  });

  it('fails production startup for missing, empty, public-example, or short secrets', () => {
    const production = { NODE_ENV: 'production' };
    expect(() => resolveGuestTokenSecret(production)).toThrow(/GUEST_TOKEN_SECRET/);
    expect(() => resolveGuestTokenSecret({ ...production, GUEST_TOKEN_SECRET: '   ' })).toThrow(
      /GUEST_TOKEN_SECRET/,
    );
    expect(() =>
      resolveGuestTokenSecret({ ...production, GUEST_TOKEN_SECRET: DEV_GUEST_TOKEN_SECRET }),
    ).toThrow(/non-default/);
    expect(() =>
      resolveInternalToken({ ...production, INTERNAL_TOKEN: DEV_INTERNAL_TOKEN }),
    ).toThrow(/non-default/);
    expect(() =>
      resolveInternalToken({ ...production, INTERNAL_TOKEN: 'too-short' }),
    ).toThrow(/at least 32 characters/);
    expect(() => assertRuntimeSecrets(production)).toThrow();
  });

  it('accepts distinct strong production secrets', () => {
    expect(
      assertRuntimeSecrets({
        NODE_ENV: 'production',
        GUEST_TOKEN_SECRET: STRONG,
        INTERNAL_TOKEN: `${STRONG}-internal`,
      }),
    ).toBeUndefined();
  });
});
