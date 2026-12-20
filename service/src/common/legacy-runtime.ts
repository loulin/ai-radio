/** Explicit opt-in for retired room APIs and the old background Auto-DJ. */
export function isLegacyRoomApiEnabled(
  env: Record<string, string | undefined> = process.env,
): boolean {
  return (env.AI_RADIO_LEGACY_ROOM_API_ENABLED ?? '').trim().toLowerCase() === 'true';
}

/**
 * AUTOFILL_ENABLED=true alone must never restart background generation for the
 * lean-launch service. Both the new legacy opt-in and the old knob (unless
 * explicitly false) are required.
 */
export function isLegacyAutoDjEnabled(
  env: Record<string, string | undefined> = process.env,
): boolean {
  const legacyOptIn = (env.AI_RADIO_LEGACY_AUTODJ_ENABLED ?? '').trim().toLowerCase() === 'true';
  if (!legacyOptIn) return false;
  return (env.AUTOFILL_ENABLED ?? '').trim().toLowerCase() !== 'false';
}
