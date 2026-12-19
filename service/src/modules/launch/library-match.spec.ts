import {
  extractMatchTerms,
  pickLeastRecentlyPlayed,
  rankLibraryMatches,
  scoreTrackForQuery,
  selectSimilarTracks,
  type MatchableTrack,
} from './library-match';

const track = (id: string, overrides: Partial<MatchableTrack> = {}): MatchableTrack => ({
  id,
  trackNo: 1,
  title: 'Untitled',
  caption: '',
  tags: [],
  vocalStyle: null,
  language: 'zh',
  lastPlayedAt: null,
  playCount: 0,
  ...overrides,
});

describe('library keyword / CJK bigram matching', () => {
  it('extracts latin tokens and CJK bigrams', () => {
    expect(extractMatchTerms('雨夜城市民谣')).toEqual(['雨夜', '夜城', '城市', '市民', '民谣']);
    expect(extractMatchTerms('rainy night Lo-Fi')).toEqual(['rainy', 'night', 'lo', 'fi']);
    expect(extractMatchTerms('周')).toEqual(['周']);
    expect(extractMatchTerms('  !!! ')).toEqual([]);
  });

  it('matches Chinese prompts by bigram overlap and ranks higher scores first', () => {
    const tracks = [
      track('t1', { trackNo: 1, caption: '清晨原声吉他民谣，温暖咖啡店', title: 'Morning Coffee' }),
      track('t2', { trackNo: 2, caption: '雨夜城市民谣，窗外细雨与暖黄台灯', title: 'Rainy City' }),
      track('t3', { trackNo: 3, caption: '深夜 Lo-Fi 自习节拍', title: 'Study Lo-Fi' }),
    ];
    const ranked = rankLibraryMatches(tracks, '雨夜城市民谣');
    // t2 shares all five bigrams; t1 still shares the final bigram 民谣.
    expect(ranked.map((entry) => entry.track.id)).toEqual(['t2', 't1']);
    expect(ranked[0].score).toBeGreaterThan(ranked[1].score);
    expect(rankLibraryMatches(tracks, '民谣 吉他')).toHaveLength(2);
    expect(rankLibraryMatches(tracks, 'lofi').map((entry) => entry.track.id)).toEqual(['t3']);
    expect(rankLibraryMatches(tracks, 'lo fi').map((entry) => entry.track.id)).toEqual(['t3']);
  });

  it('matches English tags/vocal style and breaks ties by least recently played', () => {
    const tracks = [
      track('played', { trackNo: 1, title: 'Neon Drive', tags: ['synthwave'], lastPlayedAt: '2026-12-18T00:00:00.000Z', playCount: 9 }),
      track('fresh', { trackNo: 2, title: 'Neon Nights', tags: ['synthwave'], lastPlayedAt: null, playCount: 0 }),
    ];
    const ranked = rankLibraryMatches(tracks, 'neon synthwave');
    expect(ranked[0].track.id).toBe('fresh');
    expect(ranked.map((entry) => entry.track.id)).toEqual(['fresh', 'played']);
  });

  it('picks the least recently played track deterministically', () => {
    const tracks = [
      track('old', { trackNo: 3, lastPlayedAt: '2026-12-01T00:00:00.000Z', playCount: 2 }),
      track('never', { trackNo: 5, lastPlayedAt: null, playCount: 0 }),
      track('recent', { trackNo: 1, lastPlayedAt: '2026-12-18T00:00:00.000Z', playCount: 0 }),
      track('never2', { trackNo: 2, lastPlayedAt: null, playCount: 0 }),
    ];
    expect(pickLeastRecentlyPlayed(tracks)?.id).toBe('never2');
    expect(pickLeastRecentlyPlayed([])).toBeNull();
  });
});

describe('semantic controlled-vocabulary matching', () => {
  it('expands query synonyms across mood, genre and activity concepts', () => {
    const tracks = [
      track('joy', { trackNo: 1, title: 'Sunday Parade', caption: 'A bright indie track for a good morning.', tags: ['joyful', 'indie pop'] }),
      track('study', { trackNo: 2, title: 'Quiet Pages', caption: 'Dusty beats for late homework sessions.', tags: ['chillhop', 'focus'] }),
      track('drive', { trackNo: 3, title: 'After Hours', caption: 'Neon-lit highway synth pulse.', tags: ['nocturnal', 'driving', 'synthwave'] }),
      track('rain', { trackNo: 4, title: 'Window Glass', caption: 'Soft acoustic guitar under a stormy sky.', tags: ['rainy', 'folk'] }),
      track('loud', { trackNo: 5, title: 'Voltage', caption: 'Heavy distorted riffs and pounding drums.', tags: ['metal', 'workout'] }),
    ];
    // "happy" finds "joyful" without sharing a keyword.
    expect(rankLibraryMatches(tracks, 'happy')[0].track.id).toBe('joy');
    // "studying" expands to study/lofi/chillhop/focus vocabulary.
    expect(rankLibraryMatches(tracks, 'music for studying')[0].track.id).toBe('study');
    // "rainy night drive" pulls in rain + night + driving synonyms.
    expect(rankLibraryMatches(tracks, 'rainy night drive')[0].track.id).toBe('drive');
    // "gym" expands to workout/energetic vocabulary.
    expect(rankLibraryMatches(tracks, 'something for the gym')[0].track.id).toBe('loud');
    // "relaxing" finds chill/lofi tracks via synonyms.
    const relaxing = rankLibraryMatches(tracks, 'relaxing music').map((entry) => entry.track.id);
    expect(relaxing[0]).toBe('study');
    expect(relaxing).toContain('study');
  });

  it('expands Chinese prompt words into the English controlled vocabulary', () => {
    const tracks = [
      track('rainy', { trackNo: 1, title: 'Rain on Glass', caption: 'A warm acoustic folk song for a rainy night in the city.', tags: ['rainy', 'night', 'city', 'folk'] }),
      track('party', { trackNo: 2, title: 'Neon Dancefloor', caption: 'Upbeat electronic dance pop for a party.', tags: ['upbeat', 'dance', 'pop'], vocalStyle: 'male vocal' }),
    ];
    expect(rankLibraryMatches(tracks, '雨夜城市民谣')[0].track.id).toBe('rainy');
    expect(rankLibraryMatches(tracks, '适合学习的轻音乐')[0].track.id).toBe('rainy');
    expect(rankLibraryMatches(tracks, '欢快的舞会音乐')[0].track.id).toBe('party');
  });

  it('ranks title/tag/vocal/language field hits and supports language names', () => {
    const tracks = [
      track('tag', { trackNo: 1, title: 'Untitled One', caption: 'A quiet piece.', tags: ['female vocal', 'piano'], vocalStyle: 'warm female vocal' }),
      track('caption', { trackNo: 2, title: 'Untitled Two', caption: 'A soft female vocal hums over rain.', tags: [] }),
      track('spanish', { trackNo: 3, title: 'Noche', caption: 'Bolero night.', tags: [], language: 'es' }),
      track('instrumental', { trackNo: 4, title: 'Still Air', caption: 'A gentle ambient drone.', tags: ['ambient'], vocalStyle: null }),
    ];
    const female = rankLibraryMatches(tracks, 'female singer with piano');
    expect(female[0].track.id).toBe('tag');
    expect(female.map((entry) => entry.track.id)).toContain('caption');
    expect(rankLibraryMatches(tracks, 'spanish language')[0].track.id).toBe('spanish');
    expect(rankLibraryMatches(tracks, 'no vocals ambient')[0].track.id).toBe('instrumental');
    expect(rankLibraryMatches(tracks.filter((t) => t.id === 'caption'), 'instrumental')).toHaveLength(0);
  });

  it('returns no match for unrelated or stopword-only prompts', () => {
    const tracks = [
      track('one', { title: 'Morning Coffee', caption: 'Warm acoustic guitar.', tags: ['morning', 'folk'] }),
    ];
    expect(rankLibraryMatches(tracks, 'quantum phosphorylation zzzqx')).toEqual([]);
    expect(rankLibraryMatches(tracks, 'a song for me please')).toEqual([]);
    expect(rankLibraryMatches(tracks, '   !!!  ')).toEqual([]);
  });

  it('exposes legacy scoreTrackForQuery over all text fields', () => {
    const t = track('x', { title: 'Neon Nights', caption: 'synthwave drive', tags: ['retro'], vocalStyle: 'soft female vocal', language: 'en' });
    expect(scoreTrackForQuery(t, ['neon'])).toBeGreaterThan(0);
    expect(scoreTrackForQuery(t, ['female'])).toBeGreaterThan(0);
    expect(scoreTrackForQuery(t, ['en'])).toBeGreaterThan(0);
    expect(scoreTrackForQuery(t, ['zzz'])).toBe(0);
  });
});

describe('similar track candidates for no-match responses', () => {
  it('returns at most 3 deterministic real tracks, preferring non-excluded rotation order', () => {
    const tracks = [
      track('a', { trackNo: 1, lastPlayedAt: '2026-12-18T00:00:00.000Z', playCount: 5 }),
      track('b', { trackNo: 2, lastPlayedAt: null, playCount: 0 }),
      track('c', { trackNo: 3, lastPlayedAt: '2026-12-17T00:00:00.000Z', playCount: 1 }),
      track('d', { trackNo: 4, lastPlayedAt: null, playCount: 2 }),
      track('e', { trackNo: 5, lastPlayedAt: null, playCount: 0 }),
    ];
    const similar = selectSimilarTracks(tracks, 'quantum phosphorylation', { excludeIds: ['b'], limit: 3 });
    expect(similar.map((t) => t.id)).toEqual(['e', 'd', 'c']);
    expect(selectSimilarTracks(tracks, 'quantum', { limit: 3 })).toHaveLength(3);
    expect(selectSimilarTracks(tracks, 'quantum', { limit: 0 })).toEqual([]);
    expect(selectSimilarTracks([], 'quantum')).toEqual([]);
  });

  it('prefers closest partial token matches when semantic match is absent', () => {
    const tracks = [
      track('rainstorm', { trackNo: 1, title: 'Rainfall', caption: 'wet streets', tags: ['rainy'] }),
      track('unrelated', { trackNo: 2, title: 'Steel Mill', caption: 'hammer on metal', tags: ['industrial'] }),
    ];
    expect(selectSimilarTracks(tracks, 'rainfall symphony', { limit: 1 })[0].id).toBe('rainstorm');
  });
});
