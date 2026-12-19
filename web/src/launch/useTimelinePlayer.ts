/* HTMLAudioElement HTTP timeline player for the Midnight FM launch station. */

import { useCallback, useEffect, useRef, useState, type RefObject } from 'react';
import type { BootstrapConfig } from './bootstrap';
import { ServerClock, clampSeconds } from './clock';
import { httpJson, resolveMediaUrl } from './api';
import { fallbackPlaybackAt, parseFallbackManifest, type FallbackManifest, type FallbackTrack } from './fallbackTimeline';
import { installMediaSessionHandlers, updateMediaSessionMetadata, updateMediaSessionPlaybackState } from './mediaSession';
import { useI18n } from './i18n';
import {
  anchorFromNow,
  classifyTimelineUpdate,
  isNewTimelineInstance,
  offsetForInstance,
  parseStationNow,
  type StationNow,
  type TimelineTrack,
} from './timeline';

export const NOW_POLL_MS = 15000;
export const NOW_TIMEOUT_MS = 2500;
export const FALLBACK_STORAGE_KEY = 'ai-radio.fallback.v1';
export const FALLBACK_TIMEOUT_MS = 4000;
export const SLEEP_FADE_MS = 30_000;
export const SLEEP_TICK_MS = 250;

export type SleepTimerMinutes = 15 | 30 | 60;
export type PlayerSource = 'live' | 'fallback' | null;
export type PlayerPhase = 'idle' | 'loading' | 'buffering' | 'playing' | 'paused' | 'error';

export interface PlayerState {
  phase: PlayerPhase;
  playing: boolean;
  source: PlayerSource;
  track: TimelineTrack | null;
  nextTrack: { id: string; title: string } | null;
  durationSec: number;
  positionSec: number;
  progress: number;
  bufferSec: number;
  /** The listener's chosen volume, independent of any active sleep fade. */
  volume: number;
  muted: boolean;
  scheduleVersion: number | null;
  schedulePending: boolean;
  fallbackReason: string | null;
  error: string | null;
  blocked: boolean;
  synced: boolean;
  clockOffsetMs: number;
  rttMs: number | null;
  lastNowAtMs: number | null;
  nowFailures: number;
  preloadUrl: string | null;
  sleepEndsAtMs: number | null;
  sleepRemainingSec: number | null;
  sleepFading: boolean;
  sleepEnded: boolean;
}

export const INITIAL_PLAYER_STATE: PlayerState = {
  phase: 'idle',
  playing: false,
  source: null,
  track: null,
  nextTrack: null,
  durationSec: 0,
  positionSec: 0,
  progress: 0,
  bufferSec: 0,
  volume: 0.8,
  muted: false,
  scheduleVersion: null,
  schedulePending: false,
  fallbackReason: null,
  error: null,
  blocked: false,
  synced: false,
  clockOffsetMs: 0,
  rttMs: null,
  lastNowAtMs: null,
  nowFailures: 0,
  preloadUrl: null,
  sleepEndsAtMs: null,
  sleepRemainingSec: null,
  sleepFading: false,
  sleepEnded: false,
};

interface PlayerAnchor {
  trackId: string;
  startedAtMs: number;
  scheduleVersion: number;
  source: 'live' | 'fallback';
  durationSec: number;
  track: TimelineTrack;
  endsAtMs: number;
}

interface AudioGraph {
  context: AudioContext;
  source: MediaElementAudioSourceNode;
  gain: GainNode;
  analyser: AnalyserNode;
}

export interface TimelinePlayerApi {
  state: PlayerState;
  audioRef: RefObject<HTMLAudioElement | null>;
  /** Real WebAudio analyser when the audio graph is available; null falls back to the quiet deterministic wave. */
  analyser: AnalyserNode | null;
  enter: () => void;
  /** Resume live: fetches a fresh /v1/station/now and rejoins the current live point. */
  play: () => void;
  pause: () => void;
  togglePlay: () => void;
  setVolume: (value: number) => void;
  toggleMute: () => void;
  resync: () => Promise<void>;
  retry: () => Promise<void>;
  setSleepTimer: (minutes: SleepTimerMinutes | null) => void;
  cancelSleepTimer: () => void;
}

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => {
    window.setTimeout(resolve, ms);
  });
}

function errorName(error: unknown): string {
  if (error instanceof DOMException) return error.name;
  if (typeof error === 'object' && error !== null && 'name' in error) {
    return String((error as { name?: unknown }).name);
  }
  return '';
}

function clampVolume(value: number): number {
  return Math.max(0, Math.min(1, Number.isFinite(value) ? value : 0));
}

export interface TimelinePlayerOptions {
  /** Start playing as soon as the first timeline arrives (used when returning from a gate). */
  autoPlay?: boolean;
  /** Called when /now suggests the station settings changed (403/503, playback/maintenance gates). */
  onApiError?: () => void;
}

function isConfigRelevantNowFailure(status: number, code: string | null): boolean {
  if (status === 403 || status === 503) return true;
  return code === 'FEATURE_DISABLED'
    || code === 'PLAYBACK_DISABLED'
    || code === 'MAINTENANCE_MODE'
    || code === 'KILL_SWITCH_FORCE_LIBRARY_ONLY'
    || code === 'KILL_SWITCH_STOP_ALL_AI_GENERATION';
}

export function useTimelinePlayer(bootstrap: BootstrapConfig | null, options: TimelinePlayerOptions = {}): TimelinePlayerApi {
  const { t } = useI18n();
  const [state, setState] = useState<PlayerState>(INITIAL_PLAYER_STATE);
  const stateRef = useRef<PlayerState>(INITIAL_PLAYER_STATE);
  const audioRef = useRef<HTMLAudioElement | null>(null);
  const preloadRef = useRef<HTMLAudioElement | null>(null);
  const bootstrapRef = useRef<BootstrapConfig | null>(bootstrap);
  bootstrapRef.current = bootstrap;

  const patch = useCallback((next: Partial<PlayerState>) => {
    const merged = { ...stateRef.current, ...next };
    stateRef.current = merged;
    setState(merged);
  }, []);

  const clockRef = useRef<ServerClock | null>(null);
  const getClock = useCallback((): ServerClock => {
    if (!clockRef.current) clockRef.current = new ServerClock();
    return clockRef.current;
  }, []);

  const anchorRef = useRef<PlayerAnchor | null>(null);
  const pendingNowRef = useRef<StationNow | null>(null);
  const pendingPositionRef = useRef<number | null>(null);
  const advancingRef = useRef(false);
  const nowInflightRef = useRef(false);
  const recoveringRef = useRef(false);
  const resumeInflightRef = useRef(false);
  const wantPlayRef = useRef(options.autoPlay === true);
  const onApiErrorRef = useRef(options.onApiError);
  onApiErrorRef.current = options.onApiError;
  const nowFailuresRef = useRef(0);
  const fallbackManifestRef = useRef<FallbackManifest | null>(null);
  const initialisedForRef = useRef<string | null>(null);
  const stallTimerRef = useRef<number | null>(null);
  const errorRetryRef = useRef<number | null>(null);

  // --- Audio output, analyser graph and sleep timer -------------------------
  const userVolumeRef = useRef(INITIAL_PLAYER_STATE.volume);
  const mutedRef = useRef(false);
  const fadeRef = useRef(1);
  const sleepEndsAtRef = useRef<number | null>(null);
  const sleepIntervalRef = useRef<number | null>(null);
  const sleepEndTimeoutRef = useRef<number | null>(null);
  const graphRef = useRef<AudioGraph | null>(null);
  const graphFailedRef = useRef(false);
  const graphFadeScheduledForRef = useRef<number | null>(null);
  const [analyser, setAnalyser] = useState<AnalyserNode | null>(null);

  const applyUserVolume = useCallback(() => {
    const audio = audioRef.current;
    if (!audio) return;
    const graph = graphRef.current;
    // A running WebAudio graph fades on its own gain node; the element keeps the listener's volume.
    const graphOwnsFade = graph !== null && graph.context.state === 'running';
    const factor = graphOwnsFade ? 1 : fadeRef.current;
    audio.volume = clampVolume(userVolumeRef.current * factor);
  }, []);

  const resetGraphGain = useCallback(() => {
    graphFadeScheduledForRef.current = null;
    const graph = graphRef.current;
    if (!graph) return;
    try {
      const now = graph.context.currentTime;
      graph.gain.gain.cancelScheduledValues(now);
      graph.gain.gain.setValueAtTime(1, now);
    } catch {
      // Ignore: the element-level fallback still restores volume.
    }
  }, []);

  const scheduleGraphFade = useCallback((endsAtMs: number, remainingMs?: number) => {
    const graph = graphRef.current;
    if (!graph || graph.context.state !== 'running') return;
    try {
      const remainingSec = Math.max(0, (remainingMs ?? (endsAtMs - Date.now())) / 1000);
      const now = graph.context.currentTime;
      const gain = graph.gain.gain;
      gain.cancelScheduledValues(now);
      if (remainingSec > SLEEP_FADE_MS / 1000) {
        gain.setValueAtTime(1, now);
        gain.setValueAtTime(1, now + remainingSec - SLEEP_FADE_MS / 1000);
        gain.linearRampToValueAtTime(0, now + remainingSec);
      } else {
        gain.setValueAtTime(Math.max(0, Math.min(1, remainingSec / (SLEEP_FADE_MS / 1000))), now);
        if (remainingSec > 0.05) gain.linearRampToValueAtTime(0, now + remainingSec);
      }
      graphFadeScheduledForRef.current = endsAtMs;
    } catch {
      graphFadeScheduledForRef.current = null;
    }
  }, []);

  const ensureAudioGraph = useCallback((): AudioGraph | null => {
    const existing = graphRef.current;
    if (existing) {
      if (existing.context.state === 'suspended' && typeof existing.context.resume === 'function') {
        try {
          const resuming = existing.context.resume();
          if (resuming && typeof resuming.catch === 'function') void resuming.catch(() => {});
        } catch { /* ignore */ }
      }
      return existing;
    }
    if (graphFailedRef.current) return null;
    const audio = audioRef.current;
    if (!audio) return null;
    try {
      const holder = globalThis as unknown as {
        AudioContext?: typeof AudioContext;
        webkitAudioContext?: typeof AudioContext;
      };
      const Ctor = holder.AudioContext ?? holder.webkitAudioContext;
      if (typeof Ctor !== 'function') {
        graphFailedRef.current = true;
        return null;
      }
      const context = new Ctor();
      const gain = context.createGain();
      const node = context.createAnalyser();
      node.fftSize = 256;
      node.smoothingTimeConstant = 0.8;
      const source = context.createMediaElementSource(audio);
      source.connect(gain);
      gain.connect(node);
      node.connect(context.destination);
      graphRef.current = { context, source, gain, analyser: node };
      graphFadeScheduledForRef.current = null;
      setAnalyser(node);
      try {
        if (context.state === 'suspended') {
          const resuming = context.resume();
          if (resuming && typeof resuming.catch === 'function') void resuming.catch(() => {});
        }
      } catch { /* ignore */ }
      const endsAt = sleepEndsAtRef.current;
      if (endsAt !== null) scheduleGraphFade(endsAt);
      return graphRef.current;
    } catch {
      // WebAudio unavailable or blocked: native audio playback continues and the wave animates without data.
      graphFailedRef.current = true;
      graphRef.current = null;
      setAnalyser(null);
      return null;
    }
  }, [scheduleGraphFade]);

  const clearSleepTimers = useCallback(() => {
    if (sleepIntervalRef.current !== null) {
      window.clearInterval(sleepIntervalRef.current);
      sleepIntervalRef.current = null;
    }
    if (sleepEndTimeoutRef.current !== null) {
      window.clearTimeout(sleepEndTimeoutRef.current);
      sleepEndTimeoutRef.current = null;
    }
  }, []);

  const finishSleepTimer = useCallback(() => {
    clearSleepTimers();
    sleepEndsAtRef.current = null;
    fadeRef.current = 1;
    const audio = audioRef.current;
    const wasPlaying = audio ? !audio.paused : stateRef.current.playing;
    // End of the timer is a local stop: never auto-rejoin until the listener presses play.
    wantPlayRef.current = false;
    if (audio) audio.pause();
    resetGraphGain();
    applyUserVolume();
    patch({
      playing: false,
      phase: stateRef.current.track ? 'paused' : stateRef.current.phase,
      sleepEndsAtMs: null,
      sleepRemainingSec: null,
      sleepFading: false,
      sleepEnded: wasPlaying || stateRef.current.playing,
    });
  }, [applyUserVolume, clearSleepTimers, patch, resetGraphGain]);

  const tickSleep = useCallback(() => {
    const endsAt = sleepEndsAtRef.current;
    if (endsAt === null) return;
    const remainingMs = endsAt - Date.now();
    if (remainingMs <= 0) {
      finishSleepTimer();
      return;
    }
    const remainingSec = Math.ceil(remainingMs / 1000);
    const fading = remainingMs <= SLEEP_FADE_MS;
    fadeRef.current = fading ? Math.max(0, Math.min(1, remainingMs / SLEEP_FADE_MS)) : 1;
    const graph = graphRef.current;
    if (graph && graph.context.state === 'running' && graphFadeScheduledForRef.current !== endsAt) {
      scheduleGraphFade(endsAt);
    }
    applyUserVolume();
    const previous = stateRef.current;
    if (previous.sleepRemainingSec !== remainingSec || previous.sleepFading !== fading) {
      patch({ sleepRemainingSec: remainingSec, sleepFading: fading });
    }
  }, [applyUserVolume, finishSleepTimer, patch, scheduleGraphFade]);

  const setSleepTimer = useCallback((minutes: SleepTimerMinutes | null) => {
    clearSleepTimers();
    resetGraphGain();
    fadeRef.current = 1;
    applyUserVolume();
    if (minutes === null) {
      sleepEndsAtRef.current = null;
      patch({ sleepEndsAtMs: null, sleepRemainingSec: null, sleepFading: false, sleepEnded: false });
      return;
    }
    const durationMs = minutes * 60_000;
    const endsAt = Date.now() + durationMs;
    sleepEndsAtRef.current = endsAt;
    const graph = graphRef.current;
    if (graph && graph.context.state === 'running') scheduleGraphFade(endsAt, durationMs);
    patch({ sleepEndsAtMs: endsAt, sleepRemainingSec: minutes * 60, sleepFading: false, sleepEnded: false });
    sleepIntervalRef.current = window.setInterval(tickSleep, SLEEP_TICK_MS);
    sleepEndTimeoutRef.current = window.setTimeout(tickSleep, durationMs + 10);
  }, [applyUserVolume, clearSleepTimers, patch, resetGraphGain, scheduleGraphFade, tickSleep]);

  const cancelSleepTimer = useCallback(() => {
    setSleepTimer(null);
  }, [setSleepTimer]);

  const syncFields = useCallback((): Partial<PlayerState> => {
    const clock = getClock();
    const snap = clock.snapshot();
    return {
      synced: snap.synced,
      clockOffsetMs: snap.offsetMs,
      rttMs: snap.rttMs,
      lastNowAtMs: Date.now(),
      nowFailures: 0,
    };
  }, [getClock]);

  const prefetchNext = useCallback((trackId: string | null) => {
    const b = bootstrapRef.current;
    if (!b) return;
    if (!trackId) {
      if (preloadRef.current) preloadRef.current.removeAttribute('src');
      patch({ preloadUrl: null });
      return;
    }
    let preload = preloadRef.current;
    if (!preload) {
      preload = new Audio();
      preload.preload = 'auto';
      preload.crossOrigin = 'anonymous';
      preloadRef.current = preload;
    }
    const url = resolveMediaUrl(b.cdn_origin, `/tracks/${trackId}.m4a`);
    if (preload.src !== url) {
      preload.src = url;
      preload.load();
    }
    patch({ preloadUrl: url });
  }, [patch]);

  const attemptPlay = useCallback(() => {
    const audio = audioRef.current;
    if (!audio || !audio.src) return;
    ensureAudioGraph();
    let promise: Promise<void> | undefined;
    try {
      promise = audio.play();
    } catch {
      patch({ blocked: true, playing: false, phase: 'paused' });
      return;
    }
    if (promise) {
      void promise.catch((error: unknown) => {
        const name = errorName(error);
        if (name === 'NotAllowedError') {
          wantPlayRef.current = false;
          patch({ blocked: true, playing: false, phase: 'paused' });
        } else if (name === 'AbortError') {
          // Paused or source replaced mid-request: not an error.
        } else {
          patch({ error: "Playback couldn't start. Please try again." });
        }
      });
    }
  }, [ensureAudioGraph, patch]);

  const applyLive = useCallback((now: StationNow) => {
    const b = bootstrapRef.current;
    const audio = audioRef.current;
    if (!b || !audio) return;
    const clock = getClock();
    const durationMs = Math.max(1, Math.round(now.track.duration_sec * 1000));
    const startedAt = now.started_at_ms;
    const endsAt = Number.isFinite(now.ends_at_ms) && now.ends_at_ms > startedAt ? now.ends_at_ms : startedAt + durationMs;
    anchorRef.current = {
      trackId: now.track.id,
      startedAtMs: startedAt,
      scheduleVersion: now.schedule_version,
      source: 'live',
      durationSec: now.track.duration_sec,
      track: now.track,
      endsAtMs: endsAt,
    };
    pendingNowRef.current = null;
    advancingRef.current = false;
    nowFailuresRef.current = 0;
    const offset = offsetForInstance(clock.now(), startedAt, now.track.duration_sec);
    const url = resolveMediaUrl(b.cdn_origin, now.track.audio_path);
    if (audio.src !== url) {
      pendingPositionRef.current = offset;
      audio.src = url;
      try { audio.currentTime = offset; } catch { /* metadata not ready yet */ }
      audio.load();
    } else {
      pendingPositionRef.current = offset;
      if (audio.error) audio.load();
      try { audio.currentTime = offset; } catch { /* ignore */ }
    }
    patch({
      source: 'live',
      track: now.track,
      nextTrack: now.next_track,
      durationSec: now.track.duration_sec,
      positionSec: offset,
      progress: now.track.duration_sec > 0 ? offset / now.track.duration_sec : 0,
      scheduleVersion: now.schedule_version,
      schedulePending: false,
      fallbackReason: null,
      error: null,
      ...syncFields(),
    });
    prefetchNext(now.next_track_id ?? now.next_track?.id ?? null);
    if (wantPlayRef.current) attemptPlay();
    else audio.pause();
  }, [attemptPlay, getClock, patch, prefetchNext, syncFields]);

  const fallbackTrackToTimeline = (track: FallbackTrack): TimelineTrack => ({
    id: track.id,
    track_no: null,
    title: track.title,
    caption: track.caption,
    duration_sec: track.duration_sec,
    is_ai_generated: track.is_ai_generated,
    audio_path: track.audio_path,
  });

  const applyFallback = useCallback((manifest: FallbackManifest, reason: string) => {
    const b = bootstrapRef.current;
    const audio = audioRef.current;
    if (!b || !audio) return false;
    const position = fallbackPlaybackAt(manifest, getClock().now());
    if (!position) return false;
    const track = fallbackTrackToTimeline(position.track);
    anchorRef.current = {
      trackId: track.id,
      startedAtMs: position.startedAtMs,
      scheduleVersion: manifest.schedule_version,
      source: 'fallback',
      durationSec: track.duration_sec,
      track,
      endsAtMs: position.endsAtMs,
    };
    pendingNowRef.current = null;
    advancingRef.current = false;
    const url = resolveMediaUrl(b.cdn_origin, track.audio_path);
    if (audio.src !== url) {
      pendingPositionRef.current = position.offsetSec;
      audio.src = url;
      try { audio.currentTime = position.offsetSec; } catch { /* ignore */ }
      audio.load();
    } else {
      pendingPositionRef.current = position.offsetSec;
      if (audio.error) audio.load();
      try { audio.currentTime = position.offsetSec; } catch { /* ignore */ }
    }
    const nextIndex = (position.index + 1) % manifest.tracks.length;
    const next = manifest.tracks.length > 1 ? manifest.tracks[nextIndex] : null;
    patch({
      source: 'fallback',
      track,
      nextTrack: next ? { id: next.id, title: next.title } : null,
      durationSec: track.duration_sec,
      positionSec: position.offsetSec,
      progress: track.duration_sec > 0 ? position.offsetSec / track.duration_sec : 0,
      scheduleVersion: manifest.schedule_version,
      schedulePending: false,
      fallbackReason: reason,
      error: null,
    });
    prefetchNext(next ? next.id : null);
    if (wantPlayRef.current) attemptPlay();
    else audio.pause();
    return true;
  }, [attemptPlay, getClock, patch, prefetchNext]);

  const readFallbackFromStorage = useCallback((): FallbackManifest | null => {
    if (fallbackManifestRef.current) return fallbackManifestRef.current;
    try {
      if (typeof window === 'undefined' || !window.localStorage) return null;
      const raw = window.localStorage.getItem(FALLBACK_STORAGE_KEY);
      if (!raw) return null;
      const parsed = parseFallbackManifest(JSON.parse(raw) as unknown);
      if (parsed) {
        fallbackManifestRef.current = parsed;
        return parsed;
      }
    } catch {
      // corrupt cache: ignore
    }
    return null;
  }, []);

  const getFallbackManifest = useCallback(async (): Promise<FallbackManifest | null> => {
    const existing = readFallbackFromStorage();
    if (existing) return existing;
    const b = bootstrapRef.current;
    if (!b) return null;
    const result = await httpJson(
      fetch,
      b.fallback_playlist_url,
      { method: 'GET', cache: 'no-store' },
      FALLBACK_TIMEOUT_MS,
    );
    if (!result.ok) return null;
    const manifest = parseFallbackManifest(result.data);
    if (!manifest) return null;
    fallbackManifestRef.current = manifest;
    try {
      window.localStorage.setItem(FALLBACK_STORAGE_KEY, JSON.stringify(manifest));
    } catch {
      // ignore quota/private mode
    }
    return manifest;
  }, [readFallbackFromStorage]);

  const enterFallback = useCallback(async (reason: string): Promise<boolean> => {
    const manifest = await getFallbackManifest();
    if (manifest) return applyFallback(manifest, reason);
    if (!anchorRef.current) {
      patch({ phase: 'error', error: 'The stream is quiet right now. Trying again shortly.' });
    } else {
      patch({ fallbackReason: reason });
    }
    return false;
  }, [applyFallback, getFallbackManifest, patch]);

  const fetchNow = useCallback(async (): Promise<{ now: StationNow | null; error: string | null }> => {
    const b = bootstrapRef.current;
    if (!b) return { now: null, error: 'No bootstrap configuration.' };
    const t0 = performance.now();
    const result = await httpJson(
      fetch,
      `${b.api_origin.replace(/\/+$/, '')}/v1/station/now`,
      { method: 'GET', cache: 'no-store' },
      NOW_TIMEOUT_MS,
    );
    const t1 = performance.now();
    if (!result.ok) {
      if (isConfigRelevantNowFailure(result.status, result.problem?.code ?? null)) {
        onApiErrorRef.current?.();
      }
      return {
        now: null,
        error: result.error ?? result.problem?.code ?? result.problem?.detail ?? `HTTP ${result.status}`,
      };
    }
    const now = parseStationNow(result.data);
    if (!now) return { now: null, error: 'invalid-response' };
    getClock().sample(now.server_time_ms, t0, t1);
    return { now, error: null };
  }, [getClock]);

  const handleNow = useCallback((now: StationNow) => {
    const anchor = anchorRef.current;
    if (!anchor || anchor.source === 'fallback') {
      applyLive(now);
      return;
    }
    const action = classifyTimelineUpdate(
      { trackId: anchor.trackId, startedAtMs: anchor.startedAtMs, scheduleVersion: anchor.scheduleVersion },
      anchorFromNow(now),
    );
    if (action === 'apply') {
      applyLive(now);
      return;
    }
    if (action === 'defer') {
      pendingNowRef.current = now;
    } else {
      pendingNowRef.current = null;
    }
    patch({
      nextTrack: now.next_track,
      schedulePending: action === 'defer',
      ...syncFields(),
    });
    prefetchNext(now.next_track_id ?? now.next_track?.id ?? null);
  }, [applyLive, patch, prefetchNext, syncFields]);

  const initialise = useCallback(async () => {
    if (nowInflightRef.current) return;
    nowInflightRef.current = true;
    try {
      patch({ phase: stateRef.current.track ? stateRef.current.phase : 'loading', error: null });
      const { now } = await fetchNow();
      if (now) {
        handleNow(now);
      } else {
        nowFailuresRef.current += 1;
        patch({ nowFailures: nowFailuresRef.current });
        await enterFallback('Timeline unavailable — using the fallback playlist');
      }
    } finally {
      nowInflightRef.current = false;
    }
  }, [enterFallback, fetchNow, handleNow, patch]);

  const pollNow = useCallback(async () => {
    if (nowInflightRef.current || !bootstrapRef.current) return;
    nowInflightRef.current = true;
    try {
      const { now, error } = await fetchNow();
      if (now) {
        nowFailuresRef.current = 0;
        handleNow(now);
        return;
      }
      nowFailuresRef.current += 1;
      patch({ nowFailures: nowFailuresRef.current });
      if (error === 'timeout' || nowFailuresRef.current >= 2) {
        await enterFallback(error === 'timeout' ? 'Now timed out — using the fallback playlist' : 'Now unavailable — using the fallback playlist');
      }
    } finally {
      nowInflightRef.current = false;
    }
  }, [enterFallback, fetchNow, handleNow, patch]);

  const advanceAtBoundary = useCallback(async () => {
    if (advancingRef.current) return;
    advancingRef.current = true;
    patch({ phase: 'loading' });
    let applied = false;
    for (let attempt = 0; attempt < 4 && !applied; attempt += 1) {
      const { now } = await fetchNow();
      if (!now) break;
      const anchor = anchorRef.current;
      if (anchor && anchor.source === 'live' && !isNewTimelineInstance(anchor, anchorFromNow(now))) {
        // The server has not crossed the boundary yet: retry briefly, then fall back.
        await sleep(450);
        continue;
      }
      nowFailuresRef.current = 0;
      applyLive(now);
      applied = true;
    }
    if (applied) return;
    const anchor = anchorRef.current;
    const pending = pendingNowRef.current;
    if (anchor && pending && isNewTimelineInstance(anchor, anchorFromNow(pending))) {
      applyLive(pending);
      return;
    }
    const resumed = await enterFallback('Track boundary — using the fallback playlist');
    if (!resumed) {
      advancingRef.current = false;
      patch({ phase: anchorRef.current ? 'paused' : 'error' });
    }
  }, [applyLive, enterFallback, fetchNow, patch]);

  const recoverAudio = useCallback(async () => {
    if (recoveringRef.current) return;
    recoveringRef.current = true;
    try {
      const audio = audioRef.current;
      if (audio && audio.error) audio.load();
      const { now } = await fetchNow();
      if (now) {
        nowFailuresRef.current = 0;
        applyLive(now);
      } else {
        await enterFallback('Playback stalled — using the fallback playlist');
      }
    } finally {
      recoveringRef.current = false;
    }
  }, [applyLive, enterFallback, fetchNow]);

  const clearStallTimer = useCallback(() => {
    if (stallTimerRef.current !== null) {
      window.clearTimeout(stallTimerRef.current);
      stallTimerRef.current = null;
    }
  }, []);

  // --- Audio element listeners -------------------------------------------------
  useEffect(() => {
    const audio = audioRef.current;
    if (!audio) return;
    audio.preload = 'auto';
    audio.crossOrigin = 'anonymous';

    const onPlay = () => patch({ playing: true, blocked: false, error: null });
    const onPlaying = () => {
      clearStallTimer();
      patch({ playing: true, phase: 'playing', blocked: false, error: null });
      ensureAudioGraph();
    };
    const onPause = () => {
      patch({ playing: false });
      if (stateRef.current.phase === 'playing' || stateRef.current.phase === 'buffering') patch({ phase: 'paused' });
    };
    const onWaiting = () => {
      patch({ phase: 'buffering' });
      clearStallTimer();
      stallTimerRef.current = window.setTimeout(() => {
        const el = audioRef.current;
        if (el && !el.paused && el.readyState < 3) void recoverAudio();
      }, 4000);
    };
    const onCanPlay = () => {
      clearStallTimer();
      if (stateRef.current.phase === 'loading' || stateRef.current.phase === 'buffering') {
        patch({ phase: audio.paused ? 'paused' : 'playing' });
      }
    };
    const onLoadedMetadata = () => {
      const target = pendingPositionRef.current;
      if (target !== null) {
        pendingPositionRef.current = null;
        try { audio.currentTime = target; } catch { /* ignore */ }
      }
      if (Number.isFinite(audio.duration) && audio.duration > 0) {
        patch({ durationSec: audio.duration });
      }
    };
    const onEnded = () => {
      void advanceAtBoundary();
    };
    const onError = () => {
      if (errorRetryRef.current !== null) window.clearTimeout(errorRetryRef.current);
      patch({ phase: 'error', error: 'The stream was interrupted. Reconnecting…' });
      errorRetryRef.current = window.setTimeout(() => { void recoverAudio(); }, 700);
    };

    audio.addEventListener('play', onPlay);
    audio.addEventListener('playing', onPlaying);
    audio.addEventListener('pause', onPause);
    audio.addEventListener('waiting', onWaiting);
    audio.addEventListener('stalled', onWaiting);
    audio.addEventListener('canplay', onCanPlay);
    audio.addEventListener('loadedmetadata', onLoadedMetadata);
    audio.addEventListener('ended', onEnded);
    audio.addEventListener('error', onError);

    return () => {
      audio.removeEventListener('play', onPlay);
      audio.removeEventListener('playing', onPlaying);
      audio.removeEventListener('pause', onPause);
      audio.removeEventListener('waiting', onWaiting);
      audio.removeEventListener('stalled', onWaiting);
      audio.removeEventListener('canplay', onCanPlay);
      audio.removeEventListener('loadedmetadata', onLoadedMetadata);
      audio.removeEventListener('ended', onEnded);
      audio.removeEventListener('error', onError);
      clearStallTimer();
      if (errorRetryRef.current !== null) window.clearTimeout(errorRetryRef.current);
    };
  }, [advanceAtBoundary, clearStallTimer, ensureAudioGraph, patch, recoverAudio]);

  // --- Initial timeline load + periodic now polling ---------------------------
  useEffect(() => {
    if (!bootstrap) return;
    const key = bootstrap.api_origin;
    if (initialisedForRef.current !== key) {
      initialisedForRef.current = key;
      anchorRef.current = null;
      pendingNowRef.current = null;
      nowFailuresRef.current = 0;
      patch({ phase: 'loading' });
      void initialise();
      // Warm the fallback manifest in the background so an API failure can still play.
      void getFallbackManifest();
    }
    const timer = window.setInterval(() => { void pollNow(); }, NOW_POLL_MS);
    return () => window.clearInterval(timer);
  }, [bootstrap, getFallbackManifest, initialise, patch, pollNow]);

  // --- Position tick -----------------------------------------------------------
  useEffect(() => {
    const timer = window.setInterval(() => {
      const audio = audioRef.current;
      if (!audio) return;
      const duration = Number.isFinite(audio.duration) && audio.duration > 0
        ? audio.duration
        : stateRef.current.durationSec;
      const position = clampSeconds(audio.currentTime, duration);
      const buffered = audio.buffered && audio.buffered.length > 0 ? audio.buffered.end(audio.buffered.length - 1) : 0;
      patch({
        positionSec: position,
        durationSec: duration,
        progress: duration > 0 ? Math.min(1, position / duration) : 0,
        bufferSec: Math.max(0, buffered),
      });
    }, 250);
    return () => window.clearInterval(timer);
  }, [patch]);

  // --- Sleep timer wall-clock ticks + cleanup ----------------------------------
  useEffect(() => {
    const onVisibility = () => {
      if (typeof document !== 'undefined' && document.visibilityState === 'visible') tickSleep();
    };
    document.addEventListener('visibilitychange', onVisibility);
    return () => {
      document.removeEventListener('visibilitychange', onVisibility);
      clearSleepTimers();
      sleepEndsAtRef.current = null;
      const graph = graphRef.current;
      graphRef.current = null;
      if (graph) {
        try { graph.source.disconnect(); graph.gain.disconnect(); graph.analyser.disconnect(); } catch { /* ignore */ }
        try {
          const closing = graph.context.close();
          if (closing && typeof closing.catch === 'function') void closing.catch(() => {});
        } catch { /* ignore */ }
      }
    };
  }, [clearSleepTimers, tickSleep]);

  // --- Public controls ----------------------------------------------------------
  const resumeLive = useCallback(async (): Promise<void> => {
    if (resumeInflightRef.current) return;
    resumeInflightRef.current = true;
    patch({ blocked: false, error: null, sleepEnded: false });
    try {
      // Strict live: fetch fresh now and align to the current live point, ignoring the paused position.
      const { now } = await fetchNow();
      if (now) {
        nowFailuresRef.current = 0;
        applyLive(now);
        return;
      }
      const usedFallback = await enterFallback('Station unavailable — using the fallback playlist');
      if (!usedFallback) {
        wantPlayRef.current = false;
        patch({
          playing: false,
          phase: anchorRef.current ? 'paused' : 'error',
          error: "We couldn't reach the live station. Please try again.",
        });
      }
    } finally {
      resumeInflightRef.current = false;
    }
  }, [applyLive, enterFallback, fetchNow, patch]);

  const pause = useCallback(() => {
    wantPlayRef.current = false;
    const audio = audioRef.current;
    audio?.pause();
    patch({ playing: false, phase: stateRef.current.track ? 'paused' : stateRef.current.phase });
  }, [patch]);

  const play = useCallback(() => {
    wantPlayRef.current = true;
    patch({ blocked: false });
    // Create/resume the audio graph inside the click so playback is never routed into a suspended context.
    ensureAudioGraph();
    void resumeLive();
  }, [ensureAudioGraph, resumeLive]);

  const enter = useCallback(() => {
    wantPlayRef.current = true;
    patch({ blocked: false, sleepEnded: false });
    const audio = audioRef.current;
    if (audio && audio.src) {
      patch({ phase: 'loading' });
      attemptPlay();
    } else {
      ensureAudioGraph();
    }
    // If the first now response is still in flight, applyLive() calls attemptPlay() as soon as it lands.
  }, [attemptPlay, ensureAudioGraph, patch]);

  const togglePlay = useCallback(() => {
    if (stateRef.current.playing) pause();
    else play();
  }, [pause, play]);

  const setVolume = useCallback((value: number) => {
    const clamped = clampVolume(value);
    userVolumeRef.current = clamped;
    const audio = audioRef.current;
    if (audio && clamped > 0 && audio.muted) {
      audio.muted = false;
      mutedRef.current = false;
    }
    applyUserVolume();
    patch({ volume: clamped, muted: audio ? audio.muted : mutedRef.current });
  }, [applyUserVolume, patch]);

  const toggleMute = useCallback(() => {
    const audio = audioRef.current;
    if (!audio) return;
    audio.muted = !audio.muted;
    mutedRef.current = audio.muted;
    patch({ muted: audio.muted });
  }, [patch]);

  const resync = useCallback(async () => {
    nowFailuresRef.current = 0;
    if (nowInflightRef.current) return;
    await initialise();
  }, [initialise]);

  const retry = useCallback(async () => {
    if (stateRef.current.blocked) {
      play();
      return;
    }
    await resync();
  }, [play, resync]);

  // Keep audio volume/mute in sync with state after mount.
  useEffect(() => {
    const audio = audioRef.current;
    if (!audio) return;
    audio.volume = clampVolume(userVolumeRef.current);
    audio.muted = mutedRef.current;
  }, []);

  // --- Media Session metadata and transport handlers ---------------------------
  const playRef = useRef<() => void>(() => {});
  const pauseRef = useRef<() => void>(() => {});
  playRef.current = play;
  pauseRef.current = pause;

  useEffect(() => installMediaSessionHandlers({
    onPlay: () => playRef.current(),
    onPause: () => pauseRef.current(),
    onStop: () => pauseRef.current(),
  }), []);

  useEffect(() => {
    updateMediaSessionMetadata(state.track, t);
    return () => { updateMediaSessionMetadata(null); };
  }, [state.track, t]);

  useEffect(() => {
    updateMediaSessionPlaybackState(state.playing ? 'playing' : state.phase === 'paused' || state.blocked ? 'paused' : 'none');
  }, [state.playing, state.phase, state.blocked]);

  return {
    state,
    audioRef,
    analyser,
    enter,
    play,
    pause,
    togglePlay,
    setVolume,
    toggleMute,
    resync,
    retry,
    setSleepTimer,
    cancelSleepTimer,
  };
}
