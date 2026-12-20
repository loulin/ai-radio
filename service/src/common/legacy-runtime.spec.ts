import { isLegacyAutoDjEnabled, isLegacyRoomApiEnabled } from './legacy-runtime';

describe('retired legacy surfaces require explicit opt-in', () => {
  it('ignores AUTOFILL_ENABLED=true unless the explicit legacy opt-in is set', () => {
    expect(isLegacyAutoDjEnabled({ AUTOFILL_ENABLED: 'true' })).toBe(false);
    expect(isLegacyAutoDjEnabled({ AI_RADIO_LEGACY_AUTODJ_ENABLED: 'false', AUTOFILL_ENABLED: 'true' })).toBe(false);
    expect(isLegacyAutoDjEnabled({})).toBe(false);
  });

  it('requires both the new opt-in and not disabling the old knob', () => {
    expect(isLegacyAutoDjEnabled({ AI_RADIO_LEGACY_AUTODJ_ENABLED: 'true' })).toBe(true);
    expect(
      isLegacyAutoDjEnabled({
        AI_RADIO_LEGACY_AUTODJ_ENABLED: 'true',
        AUTOFILL_ENABLED: 'false',
      }),
    ).toBe(false);
  });

  it('keeps legacy room writes disabled unless the room flag is explicitly true', () => {
    expect(isLegacyRoomApiEnabled({})).toBe(false);
    expect(isLegacyRoomApiEnabled({ AI_RADIO_LEGACY_ROOM_API_ENABLED: 'false' })).toBe(false);
    expect(isLegacyRoomApiEnabled({ AI_RADIO_LEGACY_ROOM_API_ENABLED: 'true' })).toBe(true);
  });
});
