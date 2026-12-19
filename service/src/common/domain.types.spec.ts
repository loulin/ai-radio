import {
  computeQueueEtas,
  computeSpecHash,
  DEFAULT_ROOM_SETTINGS,
  mergeRoomSettings,
  normalizeRoomSettings,
  updateThroughputEwma,
} from './domain.types';

describe('domain pure calculations', () => {
  it('computes stable SHA-256 spec_hash with normalization and 15s duration bucketing', () => {
    const h1 = computeSpecHash({
      stationId: 'st-1',
      prompt: '  雨夜城市民谣   女声 ',
      vocalStyle: 'Female Soft',
      language: 'ZH',
      targetDurationSec: 58,
    });
    const h2 = computeSpecHash({
      stationId: 'st-1',
      prompt: '雨夜城市民谣 女声',
      vocalStyle: 'female soft',
      language: 'zh',
      targetDurationSec: 62,
    });
    expect(h1).toHaveLength(64);
    expect(h1).toBe(h2);
  });

  it('updates throughput ratio with EWMA (0.7 old + 0.3 actual)', () => {
    const next = updateThroughputEwma(2.0, 60, 20); // actual = 3.0x
    expect(next).toBe(2.3);
  });

  it('computes cumulative ETAs across queued songs with overhead', () => {
    const etas = computeQueueEtas({
      runningRemainingSec: 15,
      throughputRatio: 2.0,
      overheadSec: 5,
      queuedDurationsSec: [60, 90],
    });
    // 1st: 15 + (60/2 + 5) = 50
    // 2nd: 50 + (90/2 + 5) = 100
    expect(etas).toEqual([50, 100]);
  });
});

describe('private room settings', () => {
  it('normalizes missing, invalid and out-of-range persisted values to bounded defaults', () => {
    expect(normalizeRoomSettings(null)).toEqual(DEFAULT_ROOM_SETTINGS);
    const settings = normalizeRoomSettings({
      music_volume: 3,
      dj_volume: -1,
      ducking_db: -99,
      ambient_sound: 'unknown',
      ambient_volume: 2,
      persona_preset: 'unknown',
      sleep_timer_ends_at: 'not-a-date',
    });
    expect(settings).toEqual({
      ...DEFAULT_ROOM_SETTINGS,
      music_volume: 1,
      dj_volume: 0,
      ducking_db: -30,
      ambient_volume: 1,
    });
  });

  it('merges a patch without dropping unrelated room settings', () => {
    const first = mergeRoomSettings(DEFAULT_ROOM_SETTINGS, { music_volume: 0.4, ambient_sound: 'rain' });
    const next = mergeRoomSettings(first, { persona_preset: 'focus_buddy' });
    expect(next.music_volume).toBe(0.4);
    expect(next.ambient_sound).toBe('rain');
    expect(next.persona_preset).toBe('focus_buddy');
    expect(next.dj_volume).toBe(DEFAULT_ROOM_SETTINGS.dj_volume);
  });

  it('computes the sleep timer deadline from now and clears it with zero minutes', () => {
    const now = 1_700_000_000_000;
    const nowSpy = jest.spyOn(Date, 'now').mockReturnValue(now);
    try {
      const set = mergeRoomSettings(undefined, { sleep_timer_minutes: 30 });
      expect(set.sleep_timer_ends_at).toBe(new Date(now + 30 * 60_000).toISOString());
      expect(mergeRoomSettings(set, { sleep_timer_minutes: 0 }).sleep_timer_ends_at).toBeNull();
      expect(mergeRoomSettings(set, { sleep_timer_minutes: 999 }).sleep_timer_ends_at).toBe(
        new Date(now + 240 * 60_000).toISOString(),
      );
    } finally {
      nowSpy.mockRestore();
    }
  });
});
