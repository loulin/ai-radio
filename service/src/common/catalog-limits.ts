export const MIN_SUPPORTED_CATALOG_TRACKS = 600;

/** Station/global defaults sized for the 500-track local catalog plus generation headroom. */
export const DEFAULT_MAX_TRACKS = 1000;
export const DEFAULT_MAX_STORAGE_BYTES = 8 * 1024 * 1024 * 1024; // 8 GiB
export const DEFAULT_MAX_STORAGE_BYTES_STRING = String(DEFAULT_MAX_STORAGE_BYTES);

function parsePositiveEnvNumber(
  name: string,
  raw: string | undefined,
  fallback: number,
): number {
  if (raw === undefined || raw.trim() === '') return fallback;
  const value = Number(raw.trim());
  if (!Number.isSafeInteger(value) || value <= 0) {
    throw new Error(`${name} must be a positive integer; got '${raw}'`);
  }
  return value;
}

export function resolveGlobalMaxTracks(env: Record<string, string | undefined> = process.env): number {
  return parsePositiveEnvNumber('GLOBAL_MAX_TRACKS', env.GLOBAL_MAX_TRACKS, DEFAULT_MAX_TRACKS);
}

export function resolveGlobalMaxStorageBytes(env: Record<string, string | undefined> = process.env): number {
  return parsePositiveEnvNumber(
    'GLOBAL_MAX_STORAGE_BYTES',
    env.GLOBAL_MAX_STORAGE_BYTES,
    DEFAULT_MAX_STORAGE_BYTES,
  );
}
