import { describe, expect, it } from 'vitest';
import { describeTrack, fitPlaybackSeconds, formatTimecode } from './radioPresentation';

const track = {
  id: 't1',
  track_no: 1,
  station_id: 's1',
  title: '雨夜末班车',
  caption: '城市民谣，轻柔女声，一分钟左右',
  lyrics: null,
  vocal_style: '轻柔女声',
  language: 'zh',
  tags: [],
  duration_sec: 60,
  bpm: null,
  musical_key: null,
  audio_status: 'available' as const,
  storage_key: null,
  is_pinned: false,
  play_count: 0,
  last_played_at: null,
  created_at: '2026-12-17T00:00:00Z',
};

describe('radioPresentation', () => {
  it('formats the quiet clock with two-digit minutes and seconds', () => {
    expect(formatTimecode(42)).toBe('00:42');
    expect(formatTimecode(358)).toBe('05:58');
    expect(formatTimecode(null)).toBe('--:--');
  });

  it('folds an overrun snapshot back into the current track duration', () => {
    expect(fitPlaybackSeconds(42, 120)).toBe(42);
    expect(fitPlaybackSeconds(25043, 120)).toBe(83);
    expect(fitPlaybackSeconds(120, 120)).toBe(120);
    expect(fitPlaybackSeconds(-4, 0)).toBe(0);
  });

  it('turns real caption and vocal fields into a restrained two-part mood line', () => {
    expect(describeTrack(track)).toBe('城市民谣 · 轻柔女声');
    expect(describeTrack({ ...track, vocal_style: null })).toBe('城市民谣');
    expect(describeTrack({ ...track, caption: '', vocal_style: null })).toBe('深夜电台选曲');
  });
});
