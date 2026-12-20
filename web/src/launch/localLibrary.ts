/* Per-device favourites and recently played. Stored in localStorage with a validated schema. */

import { useCallback, useEffect, useRef, useState } from 'react';
import { asFiniteNumber, asString, isRecord } from './api';

export interface StoredTrack {
  id: string;
  title: string;
  caption: string;
  duration_sec: number;
  audio_path: string;
  track_no: number | null;
  vocal_style: string | null;
  is_ai_generated: boolean;
}

export interface TrackLike {
  id: string;
  title: string;
  caption?: string | null;
  duration_sec: number;
  audio_path: string;
  track_no?: number | null;
  vocal_style?: string | null;
  is_ai_generated?: boolean;
}

export interface StorageLike {
  getItem(key: string): string | null;
  setItem(key: string, value: string): void;
}

export const FAVOURITES_STORAGE_KEY = 'ai-radio.favourites.v1';
export const RECENT_STORAGE_KEY = 'ai-radio.recent.v1';
export const STORED_TRACKS_SCHEMA_VERSION = 1;
export const RECENT_LIMIT = 20;
/** Liked has no product limit; the numeric bound only keeps scans finite for hostile storage. */
export const FAVOURITES_LIMIT = Number.MAX_SAFE_INTEGER;

export function toStoredTrack(source: TrackLike): StoredTrack {
  return {
    id: source.id,
    title: source.title,
    caption: typeof source.caption === 'string' ? source.caption : '',
    duration_sec: source.duration_sec,
    audio_path: source.audio_path,
    track_no: typeof source.track_no === 'number' && Number.isFinite(source.track_no) ? source.track_no : null,
    vocal_style: typeof source.vocal_style === 'string' ? source.vocal_style : null,
    is_ai_generated: source.is_ai_generated !== false,
  };
}

function normalizeStoredTrack(raw: unknown): StoredTrack | null {
  if (!isRecord(raw)) return null;
  const id = asString(raw.id);
  const title = asString(raw.title);
  const audioPath = asString(raw.audio_path);
  const duration = asFiniteNumber(raw.duration_sec);
  if (!id || !title || !audioPath || duration === null || duration <= 0) return null;
  return {
    id,
    title,
    caption: asString(raw.caption) ?? '',
    duration_sec: duration,
    audio_path: audioPath,
    track_no: asFiniteNumber(raw.track_no),
    vocal_style: asString(raw.vocal_style),
    is_ai_generated: raw.is_ai_generated !== false,
  };
}

/** Parse a stored list. Invalid envelopes or entries are dropped; duplicates keep the newest. */
export function parseStoredTracks(raw: unknown, limit: number): StoredTrack[] {
  if (!isRecord(raw) || raw.schema_version !== STORED_TRACKS_SCHEMA_VERSION || !Array.isArray(raw.items)) return [];
  const result: StoredTrack[] = [];
  const seen = new Set<string>();
  for (const entry of raw.items) {
    if (result.length >= limit) break;
    const track = normalizeStoredTrack(entry);
    if (!track || seen.has(track.id)) continue;
    seen.add(track.id);
    result.push(track);
  }
  return result;
}

export function loadStoredTracks(storage: StorageLike | null, key: string, limit: number): StoredTrack[] {
  if (!storage) return [];
  try {
    const raw = storage.getItem(key);
    if (!raw) return [];
    return parseStoredTracks(JSON.parse(raw) as unknown, limit);
  } catch {
    return [];
  }
}

export function saveStoredTracks(storage: StorageLike | null, key: string, items: StoredTrack[]): boolean {
  if (!storage) return false;
  try {
    storage.setItem(key, JSON.stringify({ schema_version: STORED_TRACKS_SCHEMA_VERSION, items }));
    return true;
  } catch {
    return false;
  }
}

export function isFavouriteTrack(items: StoredTrack[], id: string): boolean {
  return items.some((item) => item.id === id);
}

export function toggleFavouriteInList(items: StoredTrack[], track: StoredTrack, limit = Number.MAX_SAFE_INTEGER): StoredTrack[] {
  if (items.some((item) => item.id === track.id)) return items.filter((item) => item.id !== track.id);
  const next = [track, ...items.filter((item) => item.id !== track.id)];
  return Number.isFinite(limit) ? next.slice(0, limit) : next;
}

/** Newest first, deduplicated by id, capped at RECENT_LIMIT. Already first is a no-op. */
export function recordRecentInList(items: StoredTrack[], track: StoredTrack, limit = RECENT_LIMIT): StoredTrack[] {
  if (items[0]?.id === track.id) return items;
  return [track, ...items.filter((item) => item.id !== track.id)].slice(0, limit);
}

function browserStorage(): StorageLike | null {
  try {
    return typeof window !== 'undefined' ? window.localStorage : null;
  } catch {
    return null;
  }
}

export interface LocalLibraryApi {
  favourites: StoredTrack[];
  recent: StoredTrack[];
  isFavourite: (id: string) => boolean;
  toggleFavourite: (track: TrackLike) => void;
  recordRecent: (track: TrackLike) => void;
  clearRecent: () => void;
}

export function useLocalLibrary(storageOverride?: StorageLike | null): LocalLibraryApi {
  const storageRef = useRef<StorageLike | null>(storageOverride !== undefined ? storageOverride : browserStorage());
  const [state, setState] = useState<{ favourites: StoredTrack[]; recent: StoredTrack[] }>(() => ({
    favourites: loadStoredTracks(storageRef.current, FAVOURITES_STORAGE_KEY, FAVOURITES_LIMIT),
    recent: loadStoredTracks(storageRef.current, RECENT_STORAGE_KEY, RECENT_LIMIT),
  }));
  const favouritesHydratedRef = useRef(false);
  const recentHydratedRef = useRef(false);

  useEffect(() => {
    if (!favouritesHydratedRef.current) {
      favouritesHydratedRef.current = true;
      return;
    }
    saveStoredTracks(storageRef.current, FAVOURITES_STORAGE_KEY, state.favourites);
  }, [state.favourites]);

  useEffect(() => {
    if (!recentHydratedRef.current) {
      recentHydratedRef.current = true;
      return;
    }
    saveStoredTracks(storageRef.current, RECENT_STORAGE_KEY, state.recent);
  }, [state.recent]);

  // Keep tabs on the same device in step when one of them changes the lists.
  useEffect(() => {
    if (typeof window === 'undefined') return;
    const onStorage = (event: StorageEvent) => {
      if (event.key !== FAVOURITES_STORAGE_KEY && event.key !== RECENT_STORAGE_KEY) return;
      setState((previous) => ({
        favourites: loadStoredTracks(storageRef.current, FAVOURITES_STORAGE_KEY, FAVOURITES_LIMIT),
        recent: loadStoredTracks(storageRef.current, RECENT_STORAGE_KEY, RECENT_LIMIT),
      }));
    };
    window.addEventListener('storage', onStorage);
    return () => window.removeEventListener('storage', onStorage);
  }, []);

  const isFavourite = useCallback((id: string) => isFavouriteTrack(state.favourites, id), [state.favourites]);

  const toggleFavourite = useCallback((input: TrackLike) => {
    const track = toStoredTrack(input);
    setState((previous) => ({
      ...previous,
      favourites: toggleFavouriteInList(previous.favourites, track),
    }));
  }, []);

  const recordRecent = useCallback((input: TrackLike) => {
    const track = toStoredTrack(input);
    setState((previous) => {
      const next = recordRecentInList(previous.recent, track);
      if (next === previous.recent) return previous;
      return { ...previous, recent: next };
    });
  }, []);

  const clearRecent = useCallback(() => {
    setState((previous) => (previous.recent.length === 0 ? previous : { ...previous, recent: [] }));
  }, []);

  return {
    favourites: state.favourites,
    recent: state.recent,
    isFavourite,
    toggleFavourite,
    recordRecent,
    clearRecent,
  };
}
