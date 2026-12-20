/**
 * Runtime secrets are fail-fast in production. The local defaults below are
 * deliberately limited to development/test so a copied .env.example can never
 * become a production credential.
 */
export const DEV_GUEST_TOKEN_SECRET = 'ai-radio-local-guest-token-dev-secret';
export const DEV_INTERNAL_TOKEN = 'ai-radio-local-internal-token';

const PUBLIC_EXAMPLE_SECRETS = new Set<string>([
  DEV_GUEST_TOKEN_SECRET,
  DEV_INTERNAL_TOKEN,
  'ai-radio-local-guest-token-dev-secret',
  'ai-radio-local-internal-token',
]);

export type RuntimeSecretName = 'GUEST_TOKEN_SECRET' | 'INTERNAL_TOKEN';

export function isProductionRuntime(env: Record<string, string | undefined> = process.env): boolean {
  return (env.NODE_ENV ?? '').trim().toLowerCase() === 'production';
}

export function resolveRuntimeSecret(
  name: RuntimeSecretName,
  devDefault: string,
  env: Record<string, string | undefined> = process.env,
): string {
  const value = (env[name] ?? '').trim();
  if (value.length === 0) {
    if (isProductionRuntime(env)) {
      throw new Error(`${name} is required in production and must not be empty`);
    }
    return devDefault;
  }
  if (isProductionRuntime(env) && (PUBLIC_EXAMPLE_SECRETS.has(value) || value.length < 32)) {
    throw new Error(
      `${name} must be a non-default secret of at least 32 characters in production`,
    );
  }
  return value;
}

export function resolveGuestTokenSecret(
  env: Record<string, string | undefined> = process.env,
): string {
  return resolveRuntimeSecret('GUEST_TOKEN_SECRET', DEV_GUEST_TOKEN_SECRET, env);
}

export function resolveInternalToken(
  env: Record<string, string | undefined> = process.env,
): string {
  return resolveRuntimeSecret('INTERNAL_TOKEN', DEV_INTERNAL_TOKEN, env);
}

/** Called before the HTTP server starts so production misconfiguration fails fast. */
export function assertRuntimeSecrets(env: Record<string, string | undefined> = process.env): void {
  resolveGuestTokenSecret(env);
  resolveInternalToken(env);
}
