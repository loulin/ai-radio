import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  Flag,
  Heart,
  Library,
  MessageSquare,
  MoreHorizontal,
  Pause,
  Play,
  Settings,
  Share2,
  Volume2,
  VolumeX,
} from 'lucide-react';
import { NightAtmosphere } from '../components/NightAtmosphere';
import { SignalWave } from '../components/SignalWave';
import { DEFAULT_LAUNCH_CONFIG, type FlagsSnapshot } from './flags';
import { GuestSession } from './session';
import { useTimelinePlayer, type SleepTimerMinutes } from './useTimelinePlayer';
import { legalHref, type BootstrapConfig, type BootstrapSource } from './bootstrap';
import { LaunchFooter } from './Footer';
import { RequestDrawer } from './RequestDrawer';
import { LibraryDrawer } from './LibraryDrawer';
import { SettingsDrawer } from './SettingsDrawer';
import { ReportDialog, type ReportTarget } from './ReportDialog';
import { DebugPanel } from './DebugPanel';
import { TrackLanding } from './TrackLanding';
import { useLocalLibrary } from './localLibrary';
import { buildTrackShareUrl, shareTrackLink } from './share';
import { formatTime } from './format';

type DrawerView = 'request' | 'library' | 'settings' | null;

const SLEEP_OPTIONS: readonly SleepTimerMinutes[] = [15, 30, 60];
/** Count a track as recently played only after this much real playback. */
export const RECENT_PLAY_THRESHOLD_MS = 3000;
const SHARE_NOTE_MS = 6000;

interface RadioRoomProps {
  config: BootstrapConfig;
  bootstrapSource: BootstrapSource;
  flagsSnapshot: FlagsSnapshot | null;
  entered: boolean;
  onEnter: () => void;
  onApiError: () => void;
  onRefreshFlags: () => void;
  /** Raw ?track= value when the app opened from a share link. */
  shareTrackParam?: string | null;
  onDismissShareTrack?: () => void;
}

interface LaunchDebug {
  bootstrap: BootstrapConfig;
  bootstrapSource: BootstrapSource;
  flags: FlagsSnapshot | null;
  entered: boolean;
  player: unknown;
  analyser: boolean;
  audio: {
    currentTime: number;
    paused: boolean;
    duration: number | null;
    readyState: number;
    src: string;
    muted: boolean;
    volume: number;
    error: number | null;
  } | null;
  refreshFlags: () => void;
  resyncPlayer: () => void;
}

interface ShareNote {
  tone: 'info' | 'error';
  text: string;
  url?: string;
}

function isDebugQuery(): boolean {
  try {
    return new URLSearchParams(window.location.search).get('debug') === '1';
  } catch {
    return false;
  }
}

export function RadioRoom({
  config,
  bootstrapSource,
  flagsSnapshot,
  entered,
  onEnter,
  onApiError,
  onRefreshFlags,
  shareTrackParam = null,
  onDismissShareTrack,
}: RadioRoomProps) {
  const [drawer, setDrawer] = useState<DrawerView>(null);
  const [reportTarget, setReportTarget] = useState<ReportTarget | null>(null);
  const [moreOpen, setMoreOpen] = useState(false);
  const [shareNote, setShareNote] = useState<ShareNote | null>(null);
  const moreRef = useRef<HTMLDivElement | null>(null);
  const shareTimerRef = useRef<number | null>(null);
  const debugEnabled = useMemo(isDebugQuery, []);

  const session = useMemo(() => new GuestSession({ apiOrigin: config.api_origin }), [config.api_origin]);
  const localLibrary = useLocalLibrary();
  const player = useTimelinePlayer(config, { autoPlay: entered, onApiError });
  const state = player.state;

  const flagsConfig = flagsSnapshot?.config ?? DEFAULT_LAUNCH_CONFIG;
  const requestFlag = flagsConfig.flags.text_song_request;
  const showRequest = requestFlag.enabled;
  const showLibrary = flagsConfig.flags.library_browse.enabled;
  const showReport = flagsConfig.flags.report_button.enabled;
  const playbackEnabled = flagsConfig.flags.radio_playback.enabled;

  useEffect(() => {
    if (drawer === 'request' && !showRequest) setDrawer(null);
    if (drawer === 'library' && !showLibrary) setDrawer(null);
  }, [drawer, showRequest, showLibrary]);

  useEffect(() => {
    if (!playbackEnabled && state.playing) player.pause();
  }, [playbackEnabled, state.playing, player]);

  // Expose a small, serialisable snapshot for acceptance / e2e checks.
  useEffect(() => {
    const audio = player.audioRef.current;
    const existing = (window as unknown as { __launchDebug?: Record<string, unknown> }).__launchDebug ?? {};
    const debug: LaunchDebug = {
      ...(existing as Partial<LaunchDebug>),
      bootstrap: config,
      bootstrapSource,
      flags: flagsSnapshot,
      entered,
      player: state,
      analyser: player.analyser !== null,
      audio: audio
        ? {
            currentTime: Number.isFinite(audio.currentTime) ? audio.currentTime : 0,
            paused: audio.paused,
            duration: Number.isFinite(audio.duration) ? audio.duration : null,
            readyState: audio.readyState,
            src: audio.src,
            muted: audio.muted,
            volume: audio.volume,
            error: audio.error ? audio.error.code : null,
          }
        : null,
      refreshFlags: onRefreshFlags,
      resyncPlayer: () => { void player.resync(); },
    };
    (window as unknown as { __launchDebug?: LaunchDebug }).__launchDebug = debug;
  }, [bootstrapSource, config, flagsSnapshot, entered, state, player, onRefreshFlags]);

  useEffect(() => {
    if (!entered) return;
    document.title = state.track?.title ? `${state.track.title} — Midnight FM` : 'Midnight FM — The Quiet Frequency';
  }, [entered, state.track?.title]);

  // Close the overflow menu on outside press or Escape.
  useEffect(() => {
    if (!moreOpen) return;
    const onPointerDown = (event: PointerEvent) => {
      if (moreRef.current && !moreRef.current.contains(event.target as Node)) setMoreOpen(false);
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setMoreOpen(false);
    };
    document.addEventListener('pointerdown', onPointerDown);
    document.addEventListener('keydown', onKeyDown);
    return () => {
      document.removeEventListener('pointerdown', onPointerDown);
      document.removeEventListener('keydown', onKeyDown);
    };
  }, [moreOpen]);

  useEffect(() => () => {
    if (shareTimerRef.current !== null) window.clearTimeout(shareTimerRef.current);
  }, []);

  // Recently played: only after the track has genuinely been playing for a short threshold.
  const recordRecent = localLibrary.recordRecent;
  useEffect(() => {
    const track = state.track;
    if (!track || !state.playing || state.phase !== 'playing' || state.error) return;
    const timer = window.setTimeout(() => { recordRecent(track); }, RECENT_PLAY_THRESHOLD_MS);
    return () => window.clearTimeout(timer);
  }, [state.track, state.playing, state.phase, state.error, recordRecent]);

  const closeDrawer = useCallback(() => setDrawer(null), []);
  const closeReport = useCallback(() => setReportTarget(null), []);

  const handleEnter = () => {
    if (!playbackEnabled) return;
    // Synthesised click: player.enter() calls audio.play() synchronously in this gesture.
    player.enter();
    onEnter();
    window.scrollTo({ top: 0 });
  };

  const handleLandingListen = () => {
    if (playbackEnabled) player.enter();
    onEnter();
    onDismissShareTrack?.();
    window.scrollTo({ top: 0 });
  };

  const openReportForTrack = useCallback(() => {
    const current = state.track;
    if (!current) return;
    setMoreOpen(false);
    setReportTarget({ trackId: current.id, title: current.title });
  }, [state.track]);

  const openReport = useCallback((target: ReportTarget) => {
    setReportTarget(target);
  }, []);

  const showShareNote = useCallback((note: ShareNote) => {
    setShareNote(note);
    if (shareTimerRef.current !== null) window.clearTimeout(shareTimerRef.current);
    shareTimerRef.current = window.setTimeout(() => { setShareNote(null); shareTimerRef.current = null; }, SHARE_NOTE_MS);
  }, []);

  const handleShareTrack = useCallback(async (target: { id: string; title: string }) => {
    const url = buildTrackShareUrl(config.web_origin, target.id);
    const outcome = await shareTrackLink({ title: target.title, url });
    if (outcome === 'cancelled') return;
    if (outcome === 'shared') showShareNote({ tone: 'info', text: 'Shared.' });
    else if (outcome === 'copied') showShareNote({ tone: 'info', text: 'Link copied.' });
    else showShareNote({ tone: 'error', text: "Couldn't copy the link. Copy it here:", url });
  }, [config.web_origin, showShareNote]);

  const track = state.track;
  const nextTitle = state.nextTrack?.title ?? null;
  const elapsed = formatTime(state.positionSec);
  const durationLabel = state.durationSec > 0 ? formatTime(state.durationSec) : '--:--';
  const progressPct = Math.max(0, Math.min(100, Math.round(state.progress * 100)));
  const progressMax = Math.max(1, Math.round(state.durationSec || 0));
  const progressValue = Math.max(0, Math.min(progressMax, Math.round(state.positionSec || 0)));
  const progressText = track ? `${elapsed} of ${durationLabel}, live progress` : 'Live progress unavailable';

  const userPaused = !state.playing && state.phase === 'paused';
  const statusKey: 'paused' | 'backup' | 'live' = userPaused ? 'paused' : state.source === 'fallback' ? 'backup' : 'live';
  const statusLabel = statusKey === 'paused' ? 'Paused' : statusKey === 'backup' ? 'Backup playlist' : 'Live';
  const liked = track ? localLibrary.isFavourite(track.id) : false;
  const showLanding = !entered && shareTrackParam !== null;
  const isOnAirNow = state.source === 'live' && track !== null && track.id === shareTrackParam;

  const welcome = (
    <main className="launch-main launch-welcome" data-testid="welcome">
      <div className="launch-welcome__copy">
        <span className="launch-rule" aria-hidden="true" />
        <h1 id="welcome-title" className="welcome__title launch-welcome__title">
          <span className="welcome__title-quiet">Stay a little</span>
          <span className="welcome__title-bright">longer.</span>
        </h1>
        <p className="welcome__lede launch-welcome__lede">
          An AI late-night station for the quiet hours. One song after another, made by machines.
        </p>

        <div className="launch-welcome__entry">
          <button
            type="button"
            className="entry entry--listen launch-start"
            data-testid="start-listening"
            disabled={!playbackEnabled}
            onClick={handleEnter}
          >
            <span className="entry__disc entry__disc--listen" aria-hidden="true">
              <Play size={24} fill="currentColor" strokeWidth={0} />
            </span>
            <span className="entry__text">
              <span className="entry__label">{playbackEnabled ? 'Start listening' : 'Playback is paused'}</span>
            </span>
          </button>

          <p className="launch-welcome__disclosure">
            <span className="launch-ai-line" data-testid="ai-disclosure">AI-generated music</span>
            <span className="launch-dot" aria-hidden="true">·</span>
            <a href={legalHref(config, 'privacy')}>Privacy</a>
            <span className="launch-dot" aria-hidden="true">·</span>
            <a href={legalHref(config, 'terms')}>Terms</a>
          </p>
          {!playbackEnabled && (
            <p className="launch-notice" role="status">The station is resting right now. Please come back soon.</p>
          )}
        </div>

        <div className="launch-welcome__secondary">
          {showRequest && (
            <button type="button" className="launch-secondary-link" onClick={() => setDrawer('request')}>
              <MessageSquare size={14} strokeWidth={1.5} aria-hidden="true" /> Request a song
            </button>
          )}
          {showLibrary && (
            <button type="button" className="launch-secondary-link" onClick={() => setDrawer('library')}>
              <Library size={14} strokeWidth={1.5} aria-hidden="true" /> Browse the library
            </button>
          )}
        </div>
        <p className="launch-welcome__privacy">No account needed · No name or email required</p>
      </div>
    </main>
  );

  const onAir = (
    <main className="launch-main launch-onair" data-testid="on-air">
      <div className="launch-onair__inner">
        <div className="launch-onair__topline">
          <span className={`onair__kicker${state.playing ? ' is-live' : ''}`} data-testid="onair-kicker">
            <span className="onair__kicker-dot" aria-hidden="true" />
            ON AIR
          </span>
          <span className="launch-topline__rule" aria-hidden="true" />
          <span className={`launch-status launch-status--${statusKey}`} data-testid="source-status" data-status={statusKey}>
            <span className="launch-status__dot" aria-hidden="true" />{statusLabel}
          </span>
        </div>

        {track ? (
          <>
            <h1 className="onair__title launch-track-title" data-testid="track-title">{track.title}</h1>
            {track.caption && <p className="onair__mood launch-track-caption" data-testid="track-caption">{track.caption}</p>}
            <p className="launch-ai-line launch-ai-line--player" data-testid="ai-label">AI-generated music</p>
          </>
        ) : (
          <div className="launch-onair__loading">
            <p className="launch-onair__loading-title">{state.error ? 'The signal is quiet.' : 'Tuning in…'}</p>
          </div>
        )}

        <div className="launch-wave" data-testid="signal-wave" data-analyser={player.analyser ? 'live' : 'fallback'}>
          <SignalWave analyser={player.analyser} active={state.playing} className="launch-wave__canvas" />
        </div>

        <div
          className="launch-progress"
          data-testid="live-progress"
          role="progressbar"
          aria-label="Live progress"
          aria-valuemin={0}
          aria-valuemax={progressMax}
          aria-valuenow={progressValue}
          aria-valuetext={progressText}
        >
          <div className="launch-progress__track" aria-hidden="true">
            <span className="launch-progress__fill" style={{ width: `${progressPct}%` }} />
          </div>
          <div className="launch-progress__times">
            <span data-testid="elapsed" className="launch-progress__elapsed">{elapsed}</span>
            <span data-testid="duration">{durationLabel}</span>
          </div>
        </div>

        <div className="launch-controls">
          <div className="launch-controls__left">
            <button
              type="button"
              className={`launch-icon-button${liked ? ' is-liked' : ''}`}
              onClick={() => { if (track) localLibrary.toggleFavourite(track); }}
              data-testid="favorite-toggle"
              aria-label="Like current track"
              aria-pressed={liked}
              disabled={!track}
            >
              <Heart size={18} strokeWidth={1.6} fill={liked ? 'currentColor' : 'none'} aria-hidden="true" />
            </button>
            <button
              type="button"
              className="launch-icon-button"
              onClick={() => { if (track) void handleShareTrack({ id: track.id, title: track.title }); }}
              data-testid="share-button"
              aria-label="Share current track"
              disabled={!track}
            >
              <Share2 size={18} strokeWidth={1.6} aria-hidden="true" />
            </button>
            <div className="launch-more" ref={moreRef}>
              <button
                type="button"
                className="launch-icon-button"
                data-testid="more-button"
                aria-label="More controls"
                aria-haspopup="menu"
                aria-expanded={moreOpen}
                onClick={() => setMoreOpen((open) => !open)}
              >
                <MoreHorizontal size={19} strokeWidth={1.6} aria-hidden="true" />
              </button>
              {moreOpen && (
                <div className="launch-more__menu" role="menu" aria-label="More controls" data-testid="more-menu">
                  {showReport && (
                    <button
                      type="button"
                      role="menuitem"
                      className="launch-more__item"
                      onClick={openReportForTrack}
                      data-testid="report-button"
                      disabled={!track}
                    >
                      <Flag size={14} strokeWidth={1.5} aria-hidden="true" /> Report
                    </button>
                  )}
                  <div className="launch-more__group" role="group" aria-label="Sleep timer">
                    <span className="launch-more__label">Sleep timer</span>
                    {state.sleepRemainingSec !== null ? (
                      <span className="launch-more__status" data-testid="sleep-menu-status">
                        Stops in {formatTime(state.sleepRemainingSec)}{state.sleepFading ? ' · fading out' : ''}
                      </span>
                    ) : (
                      <span className="launch-more__status">Fades out over the last 30 seconds.</span>
                    )}
                    <div className="launch-more__sleep-options">
                      {SLEEP_OPTIONS.map((minutes) => (
                        <button
                          key={minutes}
                          type="button"
                          role="menuitem"
                          className="launch-more__chip"
                          data-testid={`sleep-${minutes}`}
                          onClick={() => { player.setSleepTimer(minutes); setMoreOpen(false); }}
                        >
                          {minutes} min
                        </button>
                      ))}
                    </div>
                    {state.sleepRemainingSec !== null && (
                      <button
                        type="button"
                        role="menuitem"
                        className="launch-more__item launch-more__cancel"
                        data-testid="sleep-cancel-menu"
                        onClick={() => { player.cancelSleepTimer(); setMoreOpen(false); }}
                      >
                        Cancel timer
                      </button>
                    )}
                  </div>
                </div>
              )}
            </div>
          </div>

          <button
            type="button"
            className="launch-play"
            onClick={() => player.togglePlay()}
            data-testid="play-toggle"
            aria-label={state.playing ? 'Pause' : 'Play'}
            disabled={!track && !state.error}
          >
            {state.playing
              ? <Pause size={25} fill="currentColor" strokeWidth={0} aria-hidden="true" />
              : <Play size={25} fill="currentColor" strokeWidth={0} aria-hidden="true" />}
          </button>

          <div className="launch-controls__right">
            <div className="launch-volume">
              <button
                type="button"
                className="launch-volume__mute"
                onClick={() => player.toggleMute()}
                aria-label={state.muted ? 'Unmute' : 'Mute'}
                data-testid="mute-toggle"
              >
                {state.muted || state.volume === 0
                  ? <VolumeX size={17} strokeWidth={1.5} aria-hidden="true" />
                  : <Volume2 size={17} strokeWidth={1.5} aria-hidden="true" />}
              </button>
              <input
                type="range"
                className="launch-volume__range"
                data-testid="volume-slider"
                min={0}
                max={1}
                step={0.01}
                value={state.muted ? 0 : state.volume}
                onChange={(event) => player.setVolume(Number(event.target.value))}
                aria-label="Volume"
              />
            </div>
          </div>
        </div>

        <div className="launch-onair__status">
          {state.source === 'fallback' && (
            <p className="launch-notice launch-backup-notice" role="status" data-testid="backup-notice">
              Live stream unavailable — playing our backup playlist. We&apos;ll switch back automatically.
            </p>
          )}
          <p className="launch-next" data-testid="next-track-label">
            <span className="launch-next__label">Up next</span>
            <span className="launch-next__title">{nextTitle ?? 'The next song is being chosen.'}</span>
          </p>
          {statusKey === 'paused' && !state.blocked && !state.error && !state.sleepEnded && (
            <p className="launch-notice launch-paused-note" role="status" data-testid="paused-note">Play rejoins the live station.</p>
          )}
          {state.sleepRemainingSec !== null && (
            <div className="launch-sleep-status" data-testid="sleep-status" data-fading={state.sleepFading ? 'true' : 'false'}>
              <span className="launch-sleep-status__label">Sleep timer</span>
              <span className="launch-sleep-status__time" data-testid="sleep-countdown">{formatTime(state.sleepRemainingSec)}</span>
              {state.sleepFading && <span className="launch-sleep-status__fading">fading out</span>}
              <button type="button" className="launch-text-link launch-sleep-status__cancel" data-testid="sleep-cancel" onClick={() => player.cancelSleepTimer()}>Cancel</button>
            </div>
          )}
          {state.sleepEnded && (
            <p className="launch-notice launch-sleep-ended" role="status" data-testid="sleep-ended">
              The sleep timer ended playback. Play rejoins the live station.
            </p>
          )}
          {shareNote && (
            <p className={`launch-share-note${shareNote.tone === 'error' ? ' launch-share-note--error' : ''}`} role="status" data-testid="share-note">
              {shareNote.text}{shareNote.url && <> <code data-testid="share-url">{shareNote.url}</code></>}
            </p>
          )}
          {state.blocked && (
            <p className="launch-notice" role="status">Press play to start listening.</p>
          )}
          {state.error && (
            <p className="launch-notice launch-notice--error" role="alert">
              {state.error}{' '}
              <button type="button" className="launch-text-link" onClick={() => void player.retry()}>Try again</button>
            </p>
          )}
          {state.phase === 'buffering' && !state.error && (
            <p className="launch-notice" role="status">Buffering…</p>
          )}
        </div>

        {(showRequest || showLibrary) && (
          <div className="launch-actions">
            {showRequest && (
              <button type="button" className="launch-action" data-testid="request-open" onClick={() => setDrawer('request')}>
                <MessageSquare size={14} strokeWidth={1.5} aria-hidden="true" /> Request a song
              </button>
            )}
            {showLibrary && (
              <button type="button" className="launch-action" data-testid="library-open" onClick={() => setDrawer('library')}>
                <Library size={14} strokeWidth={1.5} aria-hidden="true" /> Library
              </button>
            )}
          </div>
        )}
      </div>
    </main>
  );

  return (
    <div
      className={`launch-room stage-${entered ? 'onair' : 'welcome'}${drawer ? ' has-drawer' : ''}`}
      data-testid="launch-app"
      data-stage={entered ? 'onair' : 'welcome'}
      data-entered={entered ? 'true' : 'false'}
      data-playing={state.playing ? 'true' : 'false'}
      data-source={state.source ?? 'none'}
      data-status={statusKey}
      data-track-id={state.track?.id ?? ''}
      data-schedule-version={state.scheduleVersion ?? ''}
      data-flags-version={flagsSnapshot?.config.flags_version ?? ''}
      data-flags-source={flagsSnapshot?.source ?? 'loading'}
    >
      <NightAtmosphere stage={entered ? 'onair' : 'welcome'} drawerOpen={drawer !== null} />

      <header className="launch-masthead">
        <a className="wordmark launch-wordmark" href="/" aria-label="Midnight FM — home">
          <span className="wordmark__name">MIDNIGHT <span className="wordmark__fm">FM</span></span>
          <span className="wordmark__tagline">A RADIO FOR THE HOURS BETWEEN</span>
        </a>
        <div className="launch-masthead__tools">
          <button
            type="button"
            className="launch-header-button"
            onClick={() => setDrawer('settings')}
            aria-label="Open settings"
            data-testid="settings-button"
          >
            <Settings size={15} strokeWidth={1.5} aria-hidden="true" />
            <span>Settings</span>
          </button>
        </div>
      </header>

      {showLanding ? (
        <TrackLanding
          apiOrigin={config.api_origin}
          session={session}
          rawTrackId={shareTrackParam ?? ''}
          onAirNow={isOnAirNow}
          timelineKnown={state.source !== null}
          onListen={handleLandingListen}
          onApiError={onApiError}
        />
      ) : entered ? onAir : welcome}

      <LaunchFooter config={config} />

      {debugEnabled && (
        <DebugPanel flags={flagsSnapshot} player={state} onRefresh={onRefreshFlags} />
      )}

      {drawer === 'request' && (
        <RequestDrawer
          apiOrigin={config.api_origin}
          webOrigin={config.web_origin}
          flag={requestFlag}
          session={session}
          onClose={closeDrawer}
          onApiError={onApiError}
        />
      )}
      {drawer === 'library' && (
        <LibraryDrawer
          apiOrigin={config.api_origin}
          reportEnabled={showReport}
          session={session}
          localLibrary={localLibrary}
          onClose={closeDrawer}
          onReport={openReport}
          onApiError={onApiError}
        />
      )}
      {drawer === 'settings' && (
        <SettingsDrawer config={config} onClose={closeDrawer} />
      )}

      {reportTarget && (
        <ReportDialog apiOrigin={config.api_origin} target={reportTarget} onClose={closeReport} onApiError={onApiError} />
      )}

      <audio
        ref={player.audioRef}
        data-testid="radio-audio"
        preload="auto"
        crossOrigin="anonymous"
        className="launch-audio"
        aria-hidden="true"
      />
    </div>
  );
}
