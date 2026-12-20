import { describe, expect, it, vi } from 'vitest';
import {
  FAVOURITES_LIMIT,
  FAVOURITES_STORAGE_KEY,
  RECENT_LIMIT,
  RECENT_STORAGE_KEY,
  isFavouriteTrack,
  loadStoredTracks,
  parseStoredTracks,
  recordRecentInList,
  saveStoredTracks,
  toStoredTrack,
  toggleFavouriteInList,
  type StoredTrack,
} from './localLibrary';

function track(id: string, extra: Partial<StoredTrack> = {}): StoredTrack {
  return {
    id,
    title: `Title ${id}`,
    caption: `Caption ${id}`,
    duration_sec: 120,
    audio_path: `/tracks/${id}.m4a`,
    track_no: 1,
    vocal_style: null,
    is_ai_generated: true,
    ...extra,
  };
}

describe('local library schema validation', () => {
  it('accepts only the versioned envelope and drops malformed or duplicate entries', () => {
    expect(parseStoredTracks(null, RECENT_LIMIT)).toEqual([]);
    expect(parseStoredTracks({ schema_version: 2, items: [track('a')] }, RECENT_LIMIT)).toEqual([]);
    expect(parseStoredTracks({ schema_version: 1, items: 'nope' }, RECENT_LIMIT)).toEqual([]);
    const parsed = parseStoredTracks({
      schema_version: 1,
      items: [
        track('a'),
        { ...track('a'), title: 'Duplicate should be ignored' },
        { id: 'missing-title' },
        { ...track('b'), duration_sec: 0 },
        { ...track('c'), duration_sec: '120' },
        { id: 'd', title: 'Bare', duration_sec: 60, audio_path: '/tracks/d.m4a' },
      ],
    }, RECENT_LIMIT);
    expect(parsed.map((item) => item.id)).toEqual(['a', 'd']);
    expect(parsed[0].title).toBe('Title a');
    expect(parsed[1]).toMatchObject({ caption: '', track_no: null, vocal_style: null, is_ai_generated: true });
  });

  it('caps loaded entries at the list limit', () => {
    const many = Array.from({ length: 30 }, (_, index) => track(`t${index}`));
    expect(parseStoredTracks({ schema_version: 1, items: many }, RECENT_LIMIT)).toHaveLength(RECENT_LIMIT);
    expect(parseStoredTracks({ schema_version: 1, items: many }, 5)).toHaveLength(5);
  });

  it('reads and writes versioned entries, tolerating corrupt or unavailable storage', () => {
    const memory = new Map<string, string>();
    const storage = {
      getItem: (key: string) => memory.get(key) ?? null,
      setItem: (key: string, value: string) => { memory.set(key, value); },
    };
    expect(saveStoredTracks(storage, FAVOURITES_STORAGE_KEY, [toStoredTrack(track('a'))])).toBe(true);
    const raw = JSON.parse(memory.get(FAVOURITES_STORAGE_KEY) ?? '{}') as { schema_version?: number; items?: unknown[] };
    expect(raw.schema_version).toBe(1);
    expect(raw.items).toHaveLength(1);
    expect(loadStoredTracks(storage, FAVOURITES_STORAGE_KEY, FAVOURITES_LIMIT).map((item) => item.id)).toEqual(['a']);

    memory.set(RECENT_STORAGE_KEY, '{broken json');
    expect(loadStoredTracks(storage, RECENT_STORAGE_KEY, RECENT_LIMIT)).toEqual([]);
    const throwing = { getItem: vi.fn(() => { throw new Error('blocked'); }), setItem: vi.fn(() => { throw new Error('blocked'); }) };
    expect(loadStoredTracks(throwing, RECENT_STORAGE_KEY, RECENT_LIMIT)).toEqual([]);
    expect(saveStoredTracks(throwing, RECENT_STORAGE_KEY, [track('a')])).toBe(false);
    expect(loadStoredTracks(null, RECENT_STORAGE_KEY, RECENT_LIMIT)).toEqual([]);
  });

  it('normalizes optional track fields', () => {
    expect(toStoredTrack({ id: 'x', title: 'X', duration_sec: 90, audio_path: '/tracks/x.m4a' })).toEqual({
      id: 'x', title: 'X', caption: '', duration_sec: 90, audio_path: '/tracks/x.m4a',
      track_no: null, vocal_style: null, is_ai_generated: true,
    });
  });
});

describe('local favourites and recent lists', () => {
  it('toggles favourites newest first and removes an existing id', () => {
    let items = toggleFavouriteInList([], track('a'));
    items = toggleFavouriteInList(items, track('b'));
    expect(items.map((item) => item.id)).toEqual(['b', 'a']);
    expect(isFavouriteTrack(items, 'a')).toBe(true);
    items = toggleFavouriteInList(items, track('a'));
    expect(items.map((item) => item.id)).toEqual(['b']);
    const capped = toggleFavouriteInList(items, track('c'), 1);
    expect(capped.map((item) => item.id)).toEqual(['c']);
  });

  it('never silently drops older liked songs at an arbitrary cap', () => {
    let items: StoredTrack[] = [];
    for (let index = 0; index < 250; index += 1) {
      items = toggleFavouriteInList(items, track(`fav-${index}`));
    }
    expect(items).toHaveLength(250);
    expect(items[0].id).toBe('fav-249');
    expect(items[249].id).toBe('fav-0');
    expect(loadStoredTracks({ getItem: () => JSON.stringify({ schema_version: 1, items }), setItem: () => {} }, FAVOURITES_STORAGE_KEY, FAVOURITES_LIMIT)).toHaveLength(250);
  });

  it('records recent tracks newest first, deduplicated by id and capped at 20', () => {
    let items: StoredTrack[] = [];
    for (let index = 0; index < 25; index += 1) {
      items = recordRecentInList(items, track(`t${index}`));
    }
    expect(items).toHaveLength(RECENT_LIMIT);
    expect(items[0].id).toBe('t24');
    expect(items[RECENT_LIMIT - 1].id).toBe('t5');
    const moved = recordRecentInList(items, track('t10'));
    expect(moved).toHaveLength(RECENT_LIMIT);
    expect(moved[0].id).toBe('t10');
    expect(moved.filter((item) => item.id === 't10')).toHaveLength(1);
    expect(recordRecentInList(moved, track('t10'))).toBe(moved);
  });
});
