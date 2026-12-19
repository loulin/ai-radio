import { useCallback, useEffect, useRef, useState, type FormEvent, type ReactNode } from 'react';
import {
  ArrowLeft,
  ArrowRight,
  ArrowUpRight,
  ChevronRight,
  Download,
  Languages,
  Mic,
  Pause,
  Pin,
  Play,
  RefreshCw,
  Search,
  Trash2,
  Volume2,
  VolumeX,
  X,
} from 'lucide-react';
import { RadioApiError, radioApi } from './api/radioApi';
import { NightAtmosphere, type ExperienceStage } from './components/NightAtmosphere';
import { PrivateRoomControls } from './components/PrivateRoomControls';
import { RadioDock } from './components/RadioDock';
import { NightDrawer } from './components/NightDrawer';
import { SignalWave } from './components/SignalWave';
import { useAmbientSound } from './hooks/useAmbientSound';
import { useLiveMic } from './hooks/useLiveMic';
import { useRadioAudio } from './hooks/useRadioAudio';
import { useRoomSocket } from './hooks/useRoomSocket';
import { LOCALES, LOCALE_META, useI18n, type Locale, type MessageKey, type Translate } from './i18n';
import { formatDuration, getClientSessionId } from './lib/session';
import {
  describeTrack,
  fitPlaybackSeconds,
  formatTimecode,
  itemTypeLabel,
} from './lib/radioPresentation';
import { displayTrackTitle } from './lib/trackTitle';
import type {
  CreateSongRequestResponse,
  RoomSettingsDto,
  RoomSettingsPatch,
  TrackDto,
  WaitPolicy,
} from './types/radio';

const DEFAULT_ROOM_SLUG = 'main';

const DEFAULT_PRIVATE_SETTINGS: RoomSettingsDto = {
  music_volume: 0.75,
  dj_volume: 1.0,
  ducking_db: -14,
  ambient_sound: 'none',
  ambient_volume: 0.3,
  dj_voice: null,
  persona_preset: 'late_night_companion',
  sleep_timer_ends_at: null,
};

const STYLE_PRESETS: MessageKey[] = [
  '雨夜城市民谣，轻柔女声，三分半左右',
  '深夜自习 Lo-Fi，温暖电钢琴与轻微雨声',
  '八十年代复古合成器流行，霓虹夜市氛围',
  '温柔木吉他弹唱，治愈系轻柔男声',
];

const WAIT_POLICY_LABEL: Record<WaitPolicy, MessageKey> = {
  wait: '等新歌，听暖暖聊聊',
  old_first: '先放首老歌垫垫',
};

type DrawerView = 'home' | 'request' | 'library' | 'playlist' | 'stations' | 'settings';

const NAV_ITEMS: Array<{
  view: Exclude<DrawerView, 'home'>;
  no: string;
  titleKey: MessageKey;
  english: string;
  descriptionKey: MessageKey;
}> = [
  {
    view: 'request',
    no: '01',
    titleKey: '点歌',
    english: 'MAKE A REQUEST',
    descriptionKey: '把此刻的心情，写成下一首歌。',
  },
  {
    view: 'library',
    no: '02',
    titleKey: '曲库',
    english: 'THE LIBRARY',
    descriptionKey: '在已经醒来的声音里，慢慢翻找。',
  },
  {
    view: 'playlist',
    no: '03',
    titleKey: '歌单',
    english: 'UP NEXT',
    descriptionKey: '正在发生，与马上到来的。',
  },
  {
    view: 'stations',
    no: '04',
    titleKey: '电台',
    english: 'STATIONS',
    descriptionKey: '公共频率，或只为你亮着的一扇窗。',
  },
  {
    view: 'settings',
    no: '05',
    titleKey: '设置',
    english: 'SOUND FIELD',
    descriptionKey: '调音量，调雨声，调今夜的陪伴。',
  },
];

function trackDownloadUrl(roomSlug: string, trackId: string): string {
  return '/api/v1/rooms/' + encodeURIComponent(roomSlug) + '/tracks/' + encodeURIComponent(trackId) + '/download';
}

function toFriendlyError(err: unknown, fallback: string, t: Translate, locale: Locale): string {
  if (err instanceof RadioApiError) {
    switch (err.code) {
      case 'SESSION_ACTIVE_REQUEST_LIMIT':
        return t('你已经有一首歌在制作中啦，等这首完成就能继续点下一首');
      case 'MIC_OCCUPIED':
        return t('现在有其他听众正在连麦，稍等片刻就能轮到你');
      case 'SKIP_COOLDOWN':
        return t('切歌太快啦，稍微听几秒再切吧');
      case 'STORAGE_HARD_CAP_REACHED':
        return t('曲库空间暂时满了，可以先听听电台曲库里的歌');
      case 'REQUEST_NOT_CANCELLABLE':
        return t('这首歌已经开始制作啦，暂时没办法取消');
      case 'CACHED_TRACK_NOT_FOUND':
        return t('电台曲库里暂时还没找到这首歌');
      case 'PRIVATE_ROOM_FORBIDDEN':
        return t('这是其他听众的私人房间，暂时无法操作');
      case 'PRIVATE_ROOM_LIMIT_REACHED':
        return t('当前实验私人房间已满，请稍后再试');
      default:
        return locale === 'zh-CN' ? err.message || fallback : fallback;
    }
  }
  return locale === 'zh-CN' && err instanceof Error && err.message ? err.message : fallback;
}

function Wordmark({ compact = false }: { compact?: boolean }) {
  return (
    <div className={compact ? 'wordmark wordmark--compact' : 'wordmark'} aria-label="Midnight FM">
      <span className="wordmark__name">
        MIDNIGHT <span className="wordmark__fm">FM</span>
      </span>
      {!compact && <span className="wordmark__tagline">A RADIO FOR THE HOURS BETWEEN</span>}
    </div>
  );
}

function PlayGlyph({ size = 28 }: { size?: number }) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 28 28"
      fill="none"
      aria-hidden="true"
      focusable="false"
    >
      <path
        d="M10.4 6.9 21.2 14l-10.8 7.1V6.9Z"
        stroke="currentColor"
        strokeWidth="1.45"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  );
}

function DrawerHeading({
  overline,
  title,
  intro,
}: {
  overline: string;
  title: ReactNode;
  intro?: string;
}) {
  return (
    <header className="drawer-heading">
      <p className="drawer-overline">{overline}</p>
      <h2 id="night-drawer-title" className="drawer-title">
        {title}
      </h2>
      {intro && <p className="drawer-intro">{intro}</p>}
    </header>
  );
}

export function App() {
  const { locale, setLocale, t, meta: localeMeta } = useI18n();
  const sessionId = getClientSessionId();
  const [activeRoomSlug, setActiveRoomSlug] = useState<string>(DEFAULT_ROOM_SLUG);
  const [switchingRoom, setSwitchingRoom] = useState(false);
  const [localSettings, setLocalSettings] = useState<RoomSettingsDto>(DEFAULT_PRIVATE_SETTINGS);
  const pendingPatchRef = useRef<RoomSettingsPatch>({});
  const settingsTimerRef = useRef<number | null>(null);

  const { snapshot, connectionStatus, djTranscript, error: socketError, refresh } =
    useRoomSocket(activeRoomSlug);
  const audio = useRadioAudio(activeRoomSlug, { autoStart: false });
  const mic = useLiveMic(activeRoomSlug);

  const [stage, setStage] = useState<ExperienceStage>('welcome');
  const [leavingStage, setLeavingStage] = useState(false);
  const [drawer, setDrawer] = useState<DrawerView | null>(null);
  const [waveRevealed, setWaveRevealed] = useState(false);
  const [voiceSeconds, setVoiceSeconds] = useState(0);
  const voiceStartedAtRef = useRef(0);
  const voiceReturnRef = useRef<ExperienceStage>('welcome');
  const voiceHadConnectionRef = useRef(false);
  const tunedRef = useRef(false);
  const transitioningRef = useRef(false);
  const transitionTimerRef = useRef<number | null>(null);

  const isPrivateRoom = activeRoomSlug !== DEFAULT_ROOM_SLUG || snapshot?.mode === 'private';

  useEffect(() => {
    if (snapshot?.settings) {
      setLocalSettings(snapshot.settings);
    } else if (!isPrivateRoom) {
      setLocalSettings(DEFAULT_PRIVATE_SETTINGS);
    }
  }, [isPrivateRoom, snapshot?.settings]);

  useEffect(() => {
    return () => {
      if (settingsTimerRef.current !== null) window.clearTimeout(settingsTimerRef.current);
      if (transitionTimerRef.current !== null) window.clearTimeout(transitionTimerRef.current);
    };
  }, []);

  const enterStageQuietly = useCallback((nextStage: ExperienceStage) => {
    transitioningRef.current = true;
    setLeavingStage(true);
    const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    transitionTimerRef.current = window.setTimeout(() => {
      transitionTimerRef.current = null;
      transitioningRef.current = false;
      setStage(nextStage);
      setLeavingStage(false);
    }, reduceMotion ? 0 : 360);
  }, []);

  useAmbientSound(
    localSettings.ambient_sound,
    localSettings.ambient_volume,
    isPrivateRoom && audio.isListening,
  );

  const [prompt, setPrompt] = useState('');
  const [showAdvanced, setShowAdvanced] = useState(false);
  const [lyrics, setLyrics] = useState('');
  const [vocalStyle, setVocalStyle] = useState('');
  const [language, setLanguage] = useState('zh');
  const [durationSec, setDurationSec] = useState(210);
  const [submitting, setSubmitting] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  const [lastTicket, setLastTicket] = useState<CreateSongRequestResponse | null>(null);

  const [historyTracks, setHistoryTracks] = useState<TrackDto[]>([]);
  const [historyTotal, setHistoryTotal] = useState(0);
  const [historyQuery, setHistoryQuery] = useState('');
  const [historyFilter, setHistoryFilter] = useState<'all' | 'available' | 'evicted'>('available');

  const loadHistory = useCallback(async () => {
    try {
      const pageSize = 100;
      const tracks: TrackDto[] = [];
      let offset = 0;
      let total = 0;
      do {
        const res = await radioApi.listTracks(activeRoomSlug, {
          q: historyQuery.trim() || undefined,
          audioStatus: historyFilter === 'all' ? undefined : historyFilter,
          limit: pageSize,
          offset,
        });
        tracks.push(...res.items);
        total = res.total;
        offset += res.items.length;
        if (res.items.length === 0) break;
      } while (offset < total);
      setHistoryTracks(tracks);
      setHistoryTotal(total);
    } catch {
      // Keep the last quiet page when the service is between breaths.
    }
  }, [activeRoomSlug, historyFilter, historyQuery]);

  useEffect(() => {
    void loadHistory();
  }, [loadHistory, snapshot?.version]);

  useEffect(() => {
    if (lastTicket?.outcome !== 'queued' || !lastTicket.request || !snapshot) return;
    const stillQueued = snapshot.generation_queue.some((r) => r.id === lastTicket.request?.id);
    if (!stillQueued) setLastTicket(null);
  }, [lastTicket, snapshot]);

  const showToast = useCallback((message: string) => {
    setToast(message);
    window.setTimeout(() => {
      setToast((prev) => (prev === message ? null : prev));
    }, 4500);
  }, []);
  const friendlyError = useCallback(
    (err: unknown, fallback: MessageKey) => toFriendlyError(err, t(fallback), t, locale),
    [locale, t],
  );

  useEffect(() => {
    if (stage !== 'voice') return;
    voiceStartedAtRef.current = Date.now();
    setVoiceSeconds(0);
    const id = window.setInterval(() => {
      setVoiceSeconds(Math.floor((Date.now() - voiceStartedAtRef.current) / 1000));
    }, 1000);
    return () => window.clearInterval(id);
  }, [stage]);

  useEffect(() => {
    if (stage !== 'voice') {
      voiceHadConnectionRef.current = false;
      return;
    }
    if (mic.isOnMic) {
      voiceHadConnectionRef.current = true;
      return;
    }
    if (!voiceHadConnectionRef.current) return;
    voiceHadConnectionRef.current = false;
    if (!mic.error) setStage(voiceReturnRef.current);
  }, [mic.error, mic.isOnMic, stage]);

  useEffect(() => {
    if (!tunedRef.current) return;
    const timer = window.setTimeout(() => {
      void audio.startListening();
    }, 70);
    return () => window.clearTimeout(timer);
  }, [activeRoomSlug, audio.startListening]);

  useEffect(() => {
    if (stage !== 'onair' || !waveRevealed) return;
    const timer = window.setTimeout(() => setWaveRevealed(false), 4800);
    return () => window.clearTimeout(timer);
  }, [stage, waveRevealed]);

  const currentTrack = snapshot?.current_track ?? null;
  const nextTrack = snapshot?.next_track ?? null;
  const playQueue = snapshot?.play_queue ?? [];
  const generationQueue = snapshot?.generation_queue ?? [];
  const currentTitle = currentTrack ? displayTrackTitle(currentTrack) : null;
  const nextTitle = nextTrack ? displayTrackTitle(nextTrack) : null;
  const currentMood = currentTrack ? describeTrack(currentTrack, t('深夜电台选曲')) : null;
  const micHolder = snapshot?.mic.holder_session_id ?? null;
  const micOccupiedByOther = micHolder !== null && micHolder !== sessionId;
  const isPlaying = audio.isListening && snapshot?.playback_state === 'playing';
  const isPaused = snapshot?.playback_state === 'paused';
  const elapsedSeconds = currentTrack
    ? fitPlaybackSeconds(snapshot?.elapsed_seconds, currentTrack.duration_sec)
    : 0;
  const liveTicket =
    lastTicket?.outcome === 'queued' && lastTicket.request
      ? snapshot?.generation_queue.find((r) => r.id === lastTicket.request?.id) ?? lastTicket.request
      : null;

  const closeDrawer = useCallback(() => setDrawer(null), []);

  const handlePatchSettings = useCallback(
    (patch: RoomSettingsPatch) => {
      setLocalSettings((prev) => {
        const next: RoomSettingsDto = { ...prev };
        if (patch.music_volume !== undefined) next.music_volume = patch.music_volume;
        if (patch.dj_volume !== undefined) next.dj_volume = patch.dj_volume;
        if (patch.ducking_db !== undefined) next.ducking_db = patch.ducking_db;
        if (patch.ambient_sound !== undefined) next.ambient_sound = patch.ambient_sound;
        if (patch.ambient_volume !== undefined) next.ambient_volume = patch.ambient_volume;
        if (patch.dj_voice !== undefined) next.dj_voice = patch.dj_voice;
        if (patch.persona_preset !== undefined) next.persona_preset = patch.persona_preset;
        if (patch.sleep_timer_minutes !== undefined) {
          next.sleep_timer_ends_at =
            patch.sleep_timer_minutes === null || patch.sleep_timer_minutes <= 0
              ? null
              : new Date(Date.now() + patch.sleep_timer_minutes * 60_000).toISOString();
        } else if (patch.sleep_timer_ends_at !== undefined) {
          next.sleep_timer_ends_at = patch.sleep_timer_ends_at;
        }
        return next;
      });

      pendingPatchRef.current = { ...pendingPatchRef.current, ...patch };
      if (settingsTimerRef.current !== null) window.clearTimeout(settingsTimerRef.current);
      const targetSlug = activeRoomSlug;
      settingsTimerRef.current = window.setTimeout(() => {
        const merged = pendingPatchRef.current;
        pendingPatchRef.current = {};
        settingsTimerRef.current = null;
        void radioApi.updateRoomSettings(targetSlug, merged).catch((err) => {
          showToast(friendlyError(err, '声场设置同步失败，请稍后再试'));
        });
      }, 150);
    },
    [activeRoomSlug, friendlyError, showToast],
  );

  const handleSwitchRoom = useCallback(
    async (target: 'public' | 'private') => {
      if (switchingRoom) return;
      if (target === 'public' && !isPrivateRoom) return;
      if (target === 'private' && isPrivateRoom) return;
      setSwitchingRoom(true);
      try {
        if (mic.isOnMic) await mic.releaseAndStop();
        if (target === 'public') {
          setActiveRoomSlug(DEFAULT_ROOM_SLUG);
          setLastTicket(null);
          showToast(t('已切回公共电台'));
        } else {
          const res = await radioApi.createOrGetPrivateRoom();
          setActiveRoomSlug(res.room.slug);
          if (res.room.settings) setLocalSettings(res.room.settings);
          setLastTicket(null);
          showToast(t(res.created ? '已为你开启专属私人房间' : '已回到你的私人房间'));
        }
        setDrawer(null);
      } catch (err) {
        showToast(friendlyError(err, '切换房间失败，请稍后再试'));
      } finally {
        setSwitchingRoom(false);
      }
    },
    [friendlyError, isPrivateRoom, mic, showToast, switchingRoom, t],
  );

  const handleBeginListening = useCallback(() => {
    if (transitioningRef.current) return;
    tunedRef.current = true;
    setDrawer(null);
    setWaveRevealed(false);
    enterStageQuietly('onair');
    void audio.startListening().catch((err) => {
      showToast(friendlyError(err, '电波没有接通，请再试一次'));
    });
  }, [audio.startListening, enterStageQuietly, friendlyError, showToast]);

  const handleTogglePlayback = useCallback(async () => {
    if (!snapshot) return;
    try {
      if (snapshot.playback_state === 'playing' && audio.isListening) {
        audio.stopListening();
        await radioApi.pause(activeRoomSlug);
      } else if (snapshot.playback_state === 'paused') {
        await radioApi.resume(activeRoomSlug);
        tunedRef.current = true;
        await audio.startListening();
      } else if (snapshot.playback_state === 'playing') {
        tunedRef.current = true;
        await audio.startListening();
      } else {
        showToast(t('暖暖正在说话，等她说完，再接着听。'));
        return;
      }
      await refresh();
    } catch (err) {
      showToast(friendlyError(err, '电台暂时没有回应，稍等片刻再试。'));
    }
  }, [activeRoomSlug, audio, friendlyError, refresh, showToast, snapshot, t]);

  useEffect(() => {
    if (stage !== 'onair' || drawer !== null) return;
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.defaultPrevented || event.metaKey || event.ctrlKey || event.altKey) return;
      const target = event.target;
      if (
        target instanceof HTMLElement &&
        target.closest('input, textarea, select, button, a, [contenteditable="true"]')
      ) {
        return;
      }
      if (event.code === 'Space' || event.key === 'MediaPlayPause') {
        event.preventDefault();
        void handleTogglePlayback();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [drawer, handleTogglePlayback, stage]);

  useEffect(() => {
    document.title =
      stage === 'onair' && currentTitle
        ? currentTitle + ' · Midnight FM'
        : stage === 'voice'
          ? t('暖暖正在听 · Midnight FM')
          : 'Midnight FM — The Quiet Frequency';
  }, [currentTitle, stage, t]);

  const handleEnterVoice = useCallback(async () => {
    if (transitioningRef.current) return;
    if (mic.isOnMic) {
      setDrawer(null);
      setStage('voice');
      return;
    }
    voiceReturnRef.current = stage === 'onair' ? 'onair' : 'welcome';
    voiceHadConnectionRef.current = false;
    setDrawer(null);
    setWaveRevealed(false);
    enterStageQuietly('voice');
    await mic.acquireAndStart();
  }, [enterStageQuietly, mic, stage]);

  const handleRetryVoice = useCallback(async () => {
    voiceStartedAtRef.current = Date.now();
    setVoiceSeconds(0);
    await mic.acquireAndStart();
  }, [mic]);

  const handleEndVoice = useCallback(() => {
    const returnTo = voiceReturnRef.current;
    setStage(returnTo);
    void mic.releaseAndStop();
  }, [mic]);

  const handleSubmitRequest = async (e: FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    if (!prompt.trim() || submitting) return;
    setSubmitting(true);
    try {
      const res = await radioApi.submitSongRequest(activeRoomSlug, {
        prompt: prompt.trim(),
        lyrics: lyrics.trim() || undefined,
        vocal_style: vocalStyle.trim() || undefined,
        language,
        target_duration_sec: durationSec,
        wait_policy: 'wait',
      });
      setLastTicket(res);
      setPrompt('');
      setLyrics('');
      if (res.outcome === 'cache_hit' && res.reused_track) {
        showToast(t('曲库里刚好有《{title}》，已经直接安排播放啦', { title: res.reused_track.title }));
      } else if (res.request) {
        showToast(
          t('点歌成功！排在第 {position} 位，大约还需 {eta}', {
            position: res.request.queue_position ?? '-',
            eta: formatDuration(res.request.eta_seconds),
          }),
        );
      }
    } catch (err) {
      showToast(friendlyError(err, '点歌没发出去，请稍后再试'));
    } finally {
      setSubmitting(false);
    }
  };

  const handlePolicyChange = async (requestId: string, policy: WaitPolicy) => {
    try {
      const res = await radioApi.setWaitPolicy(activeRoomSlug, requestId, policy);
      if (policy === 'old_first' && res.fallback_track) {
        showToast(t('先为你放一首《{title}》，新歌做好了马上接上', { title: res.fallback_track.title }));
      } else {
        showToast(t(policy === 'wait' ? '好的，新歌做好前由暖暖陪大家聊会儿天' : '已切换为先听老歌，新歌继续在后台制作'));
      }
    } catch (err) {
      showToast(friendlyError(err, '切换失败，请再试一次'));
    }
  };

  const handleCancelRequest = async (requestId: string) => {
    try {
      await radioApi.cancelRequest(activeRoomSlug, requestId);
      showToast(t('已帮你取消这首点歌'));
    } catch (err) {
      showToast(friendlyError(err, '取消失败，请稍后再试'));
    }
  };

  const handlePlayCached = async (trackId: string) => {
    try {
      const res = await radioApi.playCached(activeRoomSlug, trackId);
      showToast(t('已将《{title}》加入播放列表', { title: res.track.title }));
    } catch (err) {
      showToast(friendlyError(err, '播放失败，请稍后再试'));
    }
  };

  const handleSkip = async () => {
    try {
      await radioApi.skip(activeRoomSlug);
      await refresh();
      showToast(t('已切到下一首'));
    } catch (err) {
      showToast(friendlyError(err, '暂时还切不了歌，稍等一下再试'));
    }
  };

  const handleRegenerate = async (trackId: string) => {
    try {
      const res = await radioApi.regenerateTrack(activeRoomSlug, trackId);
      setLastTicket(res);
      showToast(t('已按原来的风格重新安排制作'));
    } catch (err) {
      showToast(friendlyError(err, '重新制作失败，请稍后再试'));
    }
  };

  const handlePinToggle = async (track: TrackDto) => {
    try {
      await radioApi.setTrackPinned(activeRoomSlug, track.id, !track.is_pinned);
      await loadHistory();
      showToast(t(!track.is_pinned ? '已加入常驻收藏，这首歌会一直留在这里' : '已取消常驻收藏'));
    } catch (err) {
      showToast(friendlyError(err, '收藏更新失败，请稍后再试'));
    }
  };

  const notice = toast ?? (connectionStatus === 'reconnecting' ? socketError : null);

  return (
    <div
      className={'experience stage-' + stage + (leavingStage ? ' is-leaving' : '')}
      data-stage={stage}
      aria-busy={leavingStage}
    >
      <NightAtmosphere stage={stage} drawerOpen={drawer !== null} />

      <header className="masthead">
        <Wordmark />
        <div className="masthead__tools">
          {stage === 'onair' && (
            <div className={'air-signal' + (isPaused ? ' is-paused' : '')}>
              <span className="air-signal__dot" aria-hidden="true" />
              <span>{t(isPaused ? 'PAUSED' : 'ON AIR')}</span>
            </div>
          )}
          {stage !== 'voice' && (
            <button
              type="button"
              className="language-trigger"
              onClick={() => setDrawer('settings')}
              aria-label={t('当前语言：{language}。打开语言设置。', { language: localeMeta.nativeName })}
              title={t('切换语言')}
            >
              <Languages size={13} strokeWidth={1.4} aria-hidden="true" />
              <span className="language-trigger__short">{localeMeta.short}</span>
            </button>
          )}
          {stage !== 'voice' && (
            <button
              type="button"
              className="menu-trigger"
              onClick={() => setDrawer(drawer ? null : 'home')}
              aria-label={t('打开导航菜单')}
              aria-haspopup="dialog"
              aria-expanded={drawer !== null}
            >
              <span className="menu-trigger__label">MENU</span>
              <span className="menu-trigger__lines" aria-hidden="true">
                <i />
                <i />
                <i />
              </span>
            </button>
          )}
        </div>
      </header>

      <main className="experience__main" aria-hidden={drawer !== null}>
        {stage === 'welcome' && (
          <section className="welcome" aria-labelledby="welcome-title">
            <div className="welcome__copy">
              <p className="welcome__eyebrow">
                <span className="welcome__eyebrow-rule" aria-hidden="true" />
                THE NIGHT IS STILL YOUNG
              </p>
              <h1 id="welcome-title" className="welcome__title">
                <span className="welcome__title-quiet">{t('今晚，')}</span>
                <span className="welcome__title-bright">{t('听点什么。')}</span>
              </h1>
              <p className="welcome__lede">{t('让暖暖陪你一会儿。')}</p>

              <div className="entry-actions" role="group" aria-label={t('选择进入夜晚的方式')}>
                <button
                  type="button"
                  className="entry entry--listen"
                  onClick={() => void handleBeginListening()}
                >
                  <span className="entry__disc entry__disc--listen">
                    <PlayGlyph size={30} />
                  </span>
                  <span className="entry__text">
                    <span className="entry__label">{t('开始收听')}</span>
                    <span className="entry__sub">OPEN THE FREQUENCY</span>
                  </span>
                </button>

                <button
                  type="button"
                  className="entry entry--talk"
                  disabled={micOccupiedByOther}
                  onClick={() => void handleEnterVoice()}
                  title={micOccupiedByOther ? t('现在有其他听众正在连麦') : undefined}
                >
                  <span className="entry__disc entry__disc--talk">
                    <Mic size={23} strokeWidth={1.35} aria-hidden="true" />
                  </span>
                  <span className="entry__text">
                    <span className="entry__label">{t('和暖暖说话')}</span>
                    <span className="entry__sub">
                      {t(micOccupiedByOther ? 'THE LINE IS BUSY' : 'SHE IS LISTENING')}
                    </span>
                  </span>
                </button>
              </div>
            </div>

            <p className="welcome__foot">
              <span className="welcome__foot-mark" aria-hidden="true" />
              <span dir="ltr">24 HOURS · ALWAYS HERE</span>
            </p>
          </section>
        )}

        {stage === 'onair' && (
          <section className="onair" aria-labelledby="onair-title">
            <p className="onair__kicker">
              <span>{t(!snapshot ? 'TUNING IN' : isPaused ? 'PAUSED' : 'NOW PLAYING')}</span>
              <span className="onair__kicker-dot" aria-hidden="true" />
              <span>{formatTimecode(elapsedSeconds)}</span>
            </p>

            <div aria-live="polite">
              <h1 id="onair-title" className="onair__title">
                {currentTitle ?? t(snapshot ? '电波里，暂时只有雨声。' : '正在接通电波')}
              </h1>
              <p className="onair__mood">
                {currentMood ?? t(snapshot ? '下一首歌还没出现，去点歌台留一句话吧。' : '请稍候，夜晚正在靠近。')}
              </p>
            </div>

            <div
              className={'wave-zone' + (waveRevealed ? ' is-revealed' : '')}
              onClick={() => setWaveRevealed((value) => !value)}
              onPointerLeave={(event) => {
                if (event.pointerType === 'mouse') setWaveRevealed(false);
              }}
              role="group"
              aria-label={t('正在流动的电台声波。点击显示播放与连麦控制。')}
            >
              <SignalWave analyser={audio.analyser} active={isPlaying} variant="broadcast" />
              <div className="wave-controls" role="group" aria-label={t('电台控制')}>
                <button
                  type="button"
                  className="wave-control"
                  disabled={!snapshot}
                  aria-label={t(isPlaying ? '暂停电台' : '继续收听')}
                  onClick={(event) => {
                    event.stopPropagation();
                    void handleTogglePlayback();
                  }}
                >
                  {isPlaying ? (
                    <Pause size={18} strokeWidth={1.5} aria-hidden="true" />
                  ) : (
                    <Play size={18} strokeWidth={1.5} aria-hidden="true" />
                  )}
                </button>
                <button
                  type="button"
                  className="wave-control wave-control--voice"
                  disabled={micOccupiedByOther}
                  aria-label={t(micOccupiedByOther ? '连麦点播（当前有其他听众正在连麦）' : '连麦点播，和暖暖说话')}
                  title={t(micOccupiedByOther ? '现在有其他听众正在连麦' : '连麦点播 · 和暖暖说话')}
                  onClick={(event) => {
                    event.stopPropagation();
                    void handleEnterVoice();
                  }}
                >
                  <Mic size={18} strokeWidth={1.5} aria-hidden="true" />
                </button>
              </div>
            </div>

            <div className="onair__status" aria-hidden="true">
              <span>{t('声音正在流动')}</span>
              <span className="onair__status-rule" />
              <span dir="ltr">24H BROADCAST</span>
            </div>
            <p className="onair__companion">
              {t('暖暖正在陪你听')} <span>NIGHT SESSION</span>
            </p>
          </section>
        )}

        {stage === 'voice' && (
          <section className="voice" aria-labelledby="voice-title">
            <p className={'voice__status' + (mic.isOnMic ? ' is-connected' : '')}>
              <span className="voice__status-dot" aria-hidden="true" />
              {mic.isOnMic
                ? t('CONNECTED · {time}', { time: formatTimecode(voiceSeconds) })
                : t(mic.error ? 'LINE INTERRUPTED' : 'CONNECTING')}
            </p>
            <h1 id="voice-title" className="voice__name">
              {locale === 'zh-CN' || locale === 'ja' ? '暖暖' : locale === 'ko' ? '누안누안' : 'Nuannuan'}
            </h1>
            <p className="voice__whisper">{t('嗯，我在听。')}</p>

            <div className="voice__wave">
              <SignalWave analyser={mic.analyser} active={mic.isOnMic} variant="voice" />
            </div>

            {mic.error && (
              <p className="voice__error" role="alert">
                {mic.error}
              </p>
            )}

            <div className="voice__actions">
              {mic.error && (
                <button type="button" className="voice__retry" onClick={() => void handleRetryVoice()}>
                  {t('再试一次')}
                </button>
              )}
              <button type="button" className="voice__end" onClick={handleEndVoice}>
                <span>{t('结束对话')}</span>
              </button>
            </div>

            <p className="sr-only" aria-live="polite">
              {djTranscript}
            </p>
          </section>
        )}
      </main>

      {stage === 'onair' && drawer === null && (
        <RadioDock
          currentTitle={currentTitle}
          nextTitle={nextTitle}
          paused={isPaused}
          onOpen={() => setDrawer('playlist')}
        />
      )}

      {(notice || (mic.error && stage !== 'voice')) && (
        <div className={'toast' + (drawer !== null ? ' toast--above-drawer' : '')} role="status" aria-live="polite">
          <span className="toast__dot" aria-hidden="true" />
          <span>{notice || mic.error}</span>
        </div>
      )}

      {drawer !== null && (
        <NightDrawer onClose={closeDrawer}>
          <div className="night-drawer__top">
            <div className="night-drawer__top-left">
              {drawer === 'home' ? (
                <Wordmark compact />
              ) : (
                <button
                  type="button"
                  className="drawer-back"
                  data-drawer-autofocus="true"
                  onClick={() => setDrawer('home')}
                >
                  <ArrowLeft size={15} strokeWidth={1.4} aria-hidden="true" />
                  <span>{t('返回')}</span>
                </button>
              )}
            </div>
            <button
              type="button"
              className="drawer-close"
              data-drawer-autofocus={drawer === 'home' ? 'true' : undefined}
              onClick={closeDrawer}
              aria-label={t('关闭导航')}
            >
              <span>{t('CLOSE')}</span>
              <X size={17} strokeWidth={1.35} aria-hidden="true" />
            </button>
          </div>

          <div className="night-drawer__scroll" key={drawer}>
            {drawer === 'home' && (
              <div className="drawer-view drawer-view--home">
                <DrawerHeading
                  overline="EXPLORE THE NIGHT"
                  title={t('窗外，还有什么。')}
                  intro={t('不是另一套功能。只是几种，把夜晚继续下去的方式。')}
                />

                <nav className="drawer-nav" aria-label={t('二级功能')}>
                  {NAV_ITEMS.map((item) => (
                    <button
                      key={item.view}
                      type="button"
                      className="nav-row"
                      onClick={() => setDrawer(item.view)}
                    >
                      <span className="nav-row__no">{item.no}</span>
                      <span className="nav-row__body">
                        <span className="nav-row__heading">
                          <span className="nav-row__title">{t(item.titleKey)}</span>
                          <span className="nav-row__english">{item.english}</span>
                        </span>
                        <span className="nav-row__desc">{t(item.descriptionKey)}</span>
                      </span>
                      <ArrowUpRight className="nav-row__arrow" size={17} strokeWidth={1.2} aria-hidden="true" />
                    </button>
                  ))}
                </nav>

                <button
                  type="button"
                  className="drawer-talk"
                  disabled={micOccupiedByOther}
                  onClick={() => void handleEnterVoice()}
                >
                  <span className="drawer-talk__icon">
                    <Mic size={20} strokeWidth={1.35} aria-hidden="true" />
                  </span>
                  <span className="drawer-talk__copy">
                    <strong>{t('和暖暖说话')}</strong>
                    <small>{t(micOccupiedByOther ? '此刻，麦位有人在说话' : 'THE LINE IS OPEN')}</small>
                  </span>
                  <ArrowUpRight size={16} strokeWidth={1.2} aria-hidden="true" />
                </button>

                <div className="drawer-frequency">
                  <span className="drawer-frequency__label">ON THIS FREQUENCY</span>
                  <p>
                    {t(isPrivateRoom ? '私人房间' : '公共电台')}
                    <span>
                      {' · '}
                      {isPrivateRoom
                        ? t('只属于你')
                        : t('{count} 人正在听', { count: snapshot?.listener_count ?? 1 })}
                    </span>
                  </p>
                  <small>
                    {currentTitle
                      ? t('正在播放 · {title}', { title: currentTitle })
                      : t('还没有开始收听')}
                  </small>
                </div>

                <p className="drawer-foot">24 HOURS · ALWAYS HERE</p>
              </div>
            )}

            {drawer === 'request' && (
              <div className="drawer-view drawer-view--request">
                <DrawerHeading
                  overline="MAKE A REQUEST"
                  title={
                    <>
                      {t('想听什么，')}
                      <br />
                      {t('写给今晚。')}
                    </>
                  }
                  intro={t('写下一种感觉，不必很完整。暖暖会把它交给电台，编成下一首在这里响起的歌。')}
                />

                <form className="request-form" onSubmit={(event) => void handleSubmitRequest(event)}>
                  <label htmlFor="request-prompt" className="sr-only">
                    {t('想听什么感觉')}
                  </label>
                  <textarea
                    id="request-prompt"
                    className="request-textarea"
                    rows={4}
                    placeholder={t('比如：雨夜里的温暖民谣，轻柔女声……')}
                    value={prompt}
                    onChange={(event) => setPrompt(event.target.value)}
                  />
                  <div className="request-form__foot">
                    <span className="request-form__hint">{t('一两句话，就够了。')}</span>
                    <button
                      type="submit"
                      className="request-submit"
                      disabled={submitting || !prompt.trim()}
                    >
                      <span>{t(submitting ? '正在交给电台…' : '交给暖暖')}</span>
                      <ArrowUpRight size={16} strokeWidth={1.35} aria-hidden="true" />
                    </button>
                  </div>

                  <div className="request-ideas">
                    <span className="field-label">{t('也许，你想听')}</span>
                    <div className="request-ideas__list">
                      {STYLE_PRESETS.map((preset) => (
                        <button
                          key={preset}
                          type="button"
                          className="idea"
                          onClick={() => setPrompt(preset)}
                        >
                          {t(preset)}
                        </button>
                      ))}
                    </div>
                  </div>

                  <button
                    type="button"
                    className="request-more"
                    aria-expanded={showAdvanced}
                    onClick={() => setShowAdvanced((value) => !value)}
                  >
                    <span>{t(showAdvanced ? '收起定制' : '更多定制')}</span>
                    <span className="request-more__meta">{t('人声 · 歌词 · 时长')}</span>
                    <ChevronRight
                      className={'request-more__chevron' + (showAdvanced ? ' is-open' : '')}
                      size={15}
                      strokeWidth={1.3}
                      aria-hidden="true"
                    />
                  </button>

                  {showAdvanced && (
                    <div className="request-advanced">
                      <label className="field">
                        <span className="field-label">{t('人声风格')}</span>
                        <input
                          type="text"
                          className="night-input"
                          placeholder={t('比如：温柔女声 / 烟嗓男声 / 纯音乐')}
                          value={vocalStyle}
                          onChange={(event) => setVocalStyle(event.target.value)}
                        />
                      </label>
                      <label className="field">
                        <span className="field-label">{t('语言')}</span>
                        <select
                          className="night-select"
                          value={language}
                          onChange={(event) => setLanguage(event.target.value)}
                        >
                          <option value="zh">{t('中文')}</option>
                          <option value="en">{t('英文')}</option>
                          <option value="ja">{t('日文')}</option>
                          <option value="instrumental">{t('纯音乐')}</option>
                        </select>
                      </label>
                      <label className="field field--full">
                        <span className="field-label">
                          {t('歌曲时长')}{' '}
                          <span className="field-value">
                            {t('约 {time}', { time: formatDuration(durationSec) })}
                          </span>
                        </span>
                        <input
                          className="night-range"
                          type="range"
                          min="30"
                          max="300"
                          step="15"
                          value={durationSec}
                          onChange={(event) => setDurationSec(Number(event.target.value))}
                        />
                      </label>
                      <label className="field field--full">
                        <span className="field-label">{t('写几句歌词（可选）')}</span>
                        <textarea
                          className="night-input"
                          rows={3}
                          placeholder={t('留空也没关系，电台会根据你的描述自由作词')}
                          value={lyrics}
                          onChange={(event) => setLyrics(event.target.value)}
                        />
                      </label>
                    </div>
                  )}
                </form>

                {lastTicket?.outcome === 'cache_hit' && lastTicket.reused_track && (
                  <div className="ticket ticket--hit" role="status">
                    <span className="ticket__eyebrow">A MATCH IN THE LIBRARY</span>
                    <p>
                      {t('曲库里刚好有《{title}》，已经把它送进今晚的歌单。', {
                        title: lastTicket.reused_track.title,
                      })}
                    </p>
                  </div>
                )}

                {liveTicket && (
                  <div className="ticket" role="status">
                    <span className="ticket__eyebrow">IN THE MAKING</span>
                    <h3>{t('正在为今晚，谱下一首歌。')}</h3>
                    <p className="ticket__meta">
                      {t('排在第 {position} 位 · 大约还需 {eta}', {
                        position: liveTicket.queue_position ?? 1,
                        eta: formatDuration(liveTicket.eta_seconds),
                      })}
                    </p>
                    <div className="ticket__policy">
                      <button
                        type="button"
                        className={'ticket-choice' + (liveTicket.wait_policy === 'wait' ? ' is-active' : '')}
                        onClick={() => void handlePolicyChange(liveTicket.id, 'wait')}
                      >
                        {t(WAIT_POLICY_LABEL.wait)}
                      </button>
                      <button
                        type="button"
                        className={'ticket-choice' + (liveTicket.wait_policy === 'old_first' ? ' is-active' : '')}
                        onClick={() => void handlePolicyChange(liveTicket.id, 'old_first')}
                      >
                        {t(WAIT_POLICY_LABEL.old_first)}
                      </button>
                    </div>
                  </div>
                )}
              </div>
            )}

            {drawer === 'playlist' && (
              <div className="drawer-view drawer-view--playlist">
                <DrawerHeading
                  overline="UP NEXT"
                  title={t('歌单，正在发生。')}
                  intro={t('只有你主动打开时，它才出现。')}
                />

                {currentTrack && (
                  <section className="queue-current" aria-label={t('正在播放')}>
                    <div className="queue-section__head">
                      <span>{t(isPaused ? 'PAUSED' : 'NOW PLAYING')}</span>
                      <span>{formatTimecode(elapsedSeconds)}</span>
                    </div>
                    <div className="queue-current__top">
                      <div>
                        <strong>{currentTitle}</strong>
                        <small>{currentMood}</small>
                      </div>
                      {currentTrack.audio_status === 'available' && (
                        <a
                          className="icon-link"
                          href={trackDownloadUrl(activeRoomSlug, currentTrack.id)}
                          download
                          title={t('下载音频')}
                          aria-label={t('下载 {title}', { title: currentTitle || currentTrack.caption })}
                        >
                          <Download size={14} strokeWidth={1.35} aria-hidden="true" />
                        </a>
                      )}
                    </div>
                    {currentTrack.lyrics && (
                      <details className="queue-lyrics">
                        <summary>{t('歌词')}</summary>
                        <pre>{currentTrack.lyrics}</pre>
                      </details>
                    )}
                    <button type="button" className="queue-skip" onClick={() => void handleSkip()}>
                      <span>{t('跳过这首，听下一首')}</span>
                      <ArrowRight size={14} strokeWidth={1.25} aria-hidden="true" />
                    </button>
                  </section>
                )}

                <section className="queue-section">
                  <div className="queue-section__head">
                    <span>{t('接下来播放')}</span>
                    <span>{String(playQueue.length).padStart(2, '0')}</span>
                  </div>
                  {playQueue.length > 0 ? (
                    <ul className="queue-list">
                      {playQueue.map((item, index) => (
                        <li key={item.id} className="queue-row">
                          <span className="queue-row__no">{String(index + 1).padStart(2, '0')}</span>
                          <div className="queue-row__body">
                            <strong>{displayTrackTitle(item.track)}</strong>
                            <small>
                              {formatDuration(item.track.duration_sec)} · {itemTypeLabel(item.item_type, t)}
                            </small>
                          </div>
                          {item.track.audio_status === 'available' && (
                            <a
                              className="icon-link"
                              href={trackDownloadUrl(activeRoomSlug, item.track.id)}
                              download
                              title={t('下载音频')}
                              aria-label={t('下载 {title}', {
                                title: displayTrackTitle(item.track) || item.track.caption,
                              })}
                            >
                              <Download size={14} strokeWidth={1.35} aria-hidden="true" />
                            </a>
                          )}
                        </li>
                      ))}
                    </ul>
                  ) : (
                    <p className="drawer-empty">{t('下一首还没定。去点一首吧，让电波替你等一会儿。')}</p>
                  )}
                </section>

                <section className="queue-section">
                  <div className="queue-section__head">
                    <span>{t('正在制作的新歌')}</span>
                    <span>{String(generationQueue.length).padStart(2, '0')}</span>
                  </div>
                  {generationQueue.length > 0 ? (
                    <ul className="queue-list">
                      {generationQueue.map((req) => (
                        <li key={req.id} className="queue-row queue-row--making">
                          <span className="queue-row__no queue-row__no--dot" aria-hidden="true" />
                          <div className="queue-row__body">
                            <strong>{req.prompt}</strong>
                            <small>
                              {t('第 {position} 位 · {status} · 约 {eta} · {policy}', {
                                position: req.queue_position ?? '-',
                                status: t(req.status === 'generating' ? '制作中' : '排队中'),
                                eta: formatDuration(req.eta_seconds),
                                policy: t(WAIT_POLICY_LABEL[req.wait_policy]),
                              })}
                            </small>
                          </div>
                          {req.requester_session_id === sessionId && req.status === 'queued' && (
                            <button
                              type="button"
                              className="icon-link"
                              title={t('取消点歌')}
                              aria-label={t('取消点歌')}
                              onClick={() => void handleCancelRequest(req.id)}
                            >
                              <Trash2 size={14} strokeWidth={1.35} aria-hidden="true" />
                            </button>
                          )}
                        </li>
                      ))}
                    </ul>
                  ) : (
                    <p className="drawer-empty">{t('现在没有排队中的新歌。点歌，马上就能排上。')}</p>
                  )}
                </section>

                <button
                  type="button"
                  className="drawer-text-action"
                  onClick={() => setDrawer('request')}
                >
                  <span>{t('想再听点什么？去点一首')}</span>
                  <ArrowRight size={15} strokeWidth={1.25} aria-hidden="true" />
                </button>
              </div>
            )}

            {drawer === 'library' && (
              <div className="drawer-view drawer-view--library">
                <DrawerHeading
                  overline="THE LIBRARY"
                  title={t('已经醒来的声音。')}
                  intro={t('曲库里有 {count} 首可回望的歌。慢慢翻，不必急着找。', {
                    count: historyTotal,
                  })}
                />

                <div className="library-tools">
                  <label className="library-search">
                    <Search size={15} strokeWidth={1.3} aria-hidden="true" />
                    <span className="sr-only">{t('搜索曲库')}</span>
                    <input
                      type="text"
                      placeholder={t('搜歌名或风格……')}
                      aria-label={t('搜索曲库')}
                      value={historyQuery}
                      onChange={(event) => setHistoryQuery(event.target.value)}
                    />
                  </label>
                  <div className="library-filters" role="group" aria-label={t('筛选曲库')}>
                    {([
                      ['available', '随时可播'],
                      ['evicted', '已归档'],
                      ['all', '全部'],
                    ] as const).map(([value, label]) => (
                      <button
                        key={value}
                        type="button"
                        className={'library-filter' + (historyFilter === value ? ' is-active' : '')}
                        aria-pressed={historyFilter === value}
                        onClick={() => setHistoryFilter(value)}
                      >
                        {t(label)}
                      </button>
                    ))}
                  </div>
                </div>

                {historyTracks.length > 0 ? (
                  <ul className="library-list">
                    {historyTracks.map((track) => (
                      <li key={track.id} className="library-row">
                        <div className="library-row__body">
                          <strong>
                            <span className="library-row__no">
                              #{String(track.track_no).padStart(3, '0')}
                            </span>
                            {displayTrackTitle(track)}
                          </strong>
                          <small>
                            {formatDuration(track.duration_sec)} ·{' '}
                            {t('播过 {count} 次', { count: track.play_count })} ·{' '}
                            {t(track.audio_status === 'available' ? '随时可播' : '已归档')}
                          </small>
                        </div>
                        <div className="library-row__actions">
                          <button
                            type="button"
                            className={'icon-link' + (track.is_pinned ? ' is-pinned' : '')}
                            title={t('常驻收藏')}
                            aria-label={t(track.is_pinned ? '取消常驻收藏' : '加入常驻收藏')}
                            aria-pressed={track.is_pinned}
                            onClick={() => void handlePinToggle(track)}
                          >
                            <Pin size={14} strokeWidth={1.35} aria-hidden="true" />
                          </button>
                          {track.audio_status === 'available' && (
                            <a
                              className="icon-link"
                              href={trackDownloadUrl(activeRoomSlug, track.id)}
                              download
                              title={t('下载音频')}
                              aria-label={t('下载 {title}', {
                                title: displayTrackTitle(track) || track.caption,
                              })}
                            >
                              <Download size={14} strokeWidth={1.35} aria-hidden="true" />
                            </a>
                          )}
                          {track.audio_status === 'available' ? (
                            <button
                              type="button"
                              className="library-play"
                              onClick={() => void handlePlayCached(track.id)}
                            >
                              {t('播放')}
                              <Play size={11} strokeWidth={1.4} aria-hidden="true" />
                            </button>
                          ) : (
                            <button
                              type="button"
                              className="library-play"
                              onClick={() => void handleRegenerate(track.id)}
                            >
                              {t('重制')}
                              <RefreshCw size={11} strokeWidth={1.4} aria-hidden="true" />
                            </button>
                          )}
                        </div>
                      </li>
                    ))}
                  </ul>
                ) : (
                  <p className="drawer-empty">
                    {historyQuery.trim() || historyFilter !== 'all'
                      ? t('没有找到符合条件的曲目。换个关键词，或换一种筛选。')
                      : t('曲库还是空的。点一首歌，开启今晚的电台吧。')}
                  </p>
                )}
              </div>
            )}

            {drawer === 'stations' && (
              <div className="drawer-view drawer-view--stations">
                <DrawerHeading
                  overline="STATIONS"
                  title={t('今晚，在哪一扇窗后？')}
                  intro={t('公共频率与私人房间，是同一张深夜窗景的两种距离。')}
                />

                <div className="station-list">
                  <button
                    type="button"
                    className={'station-card' + (!isPrivateRoom ? ' is-current' : '')}
                    aria-pressed={!isPrivateRoom}
                    disabled={switchingRoom || !isPrivateRoom}
                    onClick={() => void handleSwitchRoom('public')}
                  >
                    <img src="/atmosphere/atmosphere_on_air.jpg" alt="" />
                    <span className="station-card__veil" aria-hidden="true" />
                    <span className="station-card__copy">
                      <span className="station-card__english">PUBLIC FREQUENCY</span>
                      <strong>{t('公共电台')}</strong>
                      <span className="station-card__desc">{t('和还醒着的人，共享同一段电波。')}</span>
                      <span className="station-card__status">
                        {!isPrivateRoom
                          ? t('你正在这里 · {count} 人', { count: snapshot?.listener_count ?? 1 })
                          : t('正在播出 · {count} 人', { count: snapshot?.listener_count ?? 1 })}
                      </span>
                    </span>
                  </button>

                  <button
                    type="button"
                    className={'station-card' + (isPrivateRoom ? ' is-current' : '')}
                    aria-pressed={isPrivateRoom}
                    disabled={switchingRoom || isPrivateRoom}
                    onClick={() => void handleSwitchRoom('private')}
                  >
                    <img src="/atmosphere/atmosphere_library.jpg" alt="" />
                    <span className="station-card__veil" aria-hidden="true" />
                    <span className="station-card__copy">
                      <span className="station-card__english">PRIVATE LISTENING ROOM</span>
                      <strong>{t('私人房间')}</strong>
                      <span className="station-card__desc">{t('只为你亮着的一扇窗。声音的远近，由你决定。')}</span>
                      <span className="station-card__status">
                        {t(isPrivateRoom ? '你正在这里 · 仅你独享' : '为你开启 · 需要时随时回来')}
                      </span>
                    </span>
                  </button>
                </div>

                <p className="drawer-note">
                  {t('换一扇窗，电波会在新的房间里重新接通。你正在收听的歌不会被打断太久。')}
                </p>
              </div>
            )}

            {drawer === 'settings' && (
              <div className="drawer-view drawer-view--settings">
                <DrawerHeading
                  overline="SOUND FIELD"
                  title={t('把夜晚，调成你的样子。')}
                  intro={t(
                    isPrivateRoom
                      ? '这里的雨声、音乐和暖暖，都只听你的。'
                      : '公共频率有自己的声场；这台设备的音量，始终由你。',
                  )}
                />

                <section className="language-field">
                  <div className="sound-field__head">
                    <span id="language-field-label" className="sound-field__label">
                      {t('界面语言')}
                    </span>
                    <span className="sound-field__value">{localeMeta.nativeName}</span>
                  </div>
                  <div
                    className="language-options"
                    role="group"
                    aria-labelledby="language-field-label"
                  >
                    {LOCALES.map((option) => {
                      const optionMeta = LOCALE_META[option];
                      return (
                        <button
                          key={option}
                          type="button"
                          className={'language-option' + (option === locale ? ' is-active' : '')}
                          aria-pressed={option === locale}
                          lang={option}
                          dir={optionMeta.dir}
                          onClick={() => setLocale(option)}
                        >
                          {optionMeta.nativeName}
                        </button>
                      );
                    })}
                  </div>
                  <p className="language-note">
                    {t('只改变界面文字，不会改变歌曲内容、点歌输入或暖暖的回复语言。')}
                  </p>
                </section>

                {isPrivateRoom ? (
                  <PrivateRoomControls settings={localSettings} onPatch={handlePatchSettings} />
                ) : (
                  <section className="public-field">
                    <span className="sound-field__label">{t('公共电台的声场')}</span>
                    <p>{t('音乐、暖暖的声音与雨量，由 Midnight FM 统一编排。想听一场只为自己的夜晚，可以去私人房间。')}</p>
                    <button type="button" className="drawer-text-action" onClick={() => setDrawer('stations')}>
                      <span>{t('选择一扇窗')}</span>
                      <ArrowRight size={15} strokeWidth={1.25} aria-hidden="true" />
                    </button>
                  </section>
                )}

                <section className="device-volume">
                  <div className="sound-field__head">
                    <span className="sound-field__label">{t('这台设备的声音')}</span>
                    <span className="sound-field__value">
                      {audio.muted ? t('已静音') : Math.round(audio.volume * 100) + '%'}
                    </span>
                  </div>
                  <div className="device-volume__row">
                    <button
                      type="button"
                      className="icon-link"
                      onClick={audio.toggleMute}
                      aria-label={t(audio.muted ? '取消静音' : '静音')}
                    >
                      {audio.muted ? (
                        <VolumeX size={17} strokeWidth={1.35} aria-hidden="true" />
                      ) : (
                        <Volume2 size={17} strokeWidth={1.35} aria-hidden="true" />
                      )}
                    </button>
                    <input
                      className="night-range"
                      type="range"
                      min="0"
                      max="1"
                      step="0.05"
                      value={audio.muted ? 0 : audio.volume}
                      onChange={(event) => audio.setVolume(Number(event.target.value))}
                      aria-label={t('本机音量')}
                    />
                  </div>
                </section>

                <div className="key-hints">
                  <p><kbd>SPACE</kbd> <span>{t('播放 / 暂停')}</span></p>
                  <p><kbd>ESC</kbd> <span>{t('关闭这一页')}</span></p>
                  <p><kbd>TAB</kbd> <span>{t('让暂停键短暂浮现')}</span></p>
                </div>
              </div>
            )}
          </div>
        </NightDrawer>
      )}
    </div>
  );
}

export default App;
