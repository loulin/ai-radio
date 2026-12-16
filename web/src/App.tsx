import { useCallback, useEffect, useState, type FormEvent } from 'react';
import {
  Headphones,
  Mic,
  MicOff,
  Pause,
  Pin,
  Play,
  Radio,
  RefreshCw,
  Send,
  SkipForward,
  Sparkles,
  Trash2,
  Users,
  Volume2,
  VolumeX,
} from 'lucide-react';
import { RadioApiError, radioApi } from './api/radioApi';
import { AmbientBackground } from './components/AmbientBackground';
import { SpectrumCanvas } from './components/SpectrumCanvas';
import { useLiveMic } from './hooks/useLiveMic';
import { useRadioAudio } from './hooks/useRadioAudio';
import { useRoomSocket } from './hooks/useRoomSocket';
import { formatDuration, getClientSessionId } from './lib/session';
import type { CreateSongRequestResponse, TrackDto, WaitPolicy } from './types/radio';

const DEFAULT_ROOM_SLUG = 'main';

const STYLE_PRESETS = [
  '雨夜城市民谣，轻柔女声，一分钟左右',
  '深夜自习 Lo-Fi，温暖电钢琴与轻微雨声',
  '80 年代复古合成器流行，霓虹夜市氛围',
  '温柔木吉他弹唱，治愈系轻柔男声',
];

const DJ_STATE_LABEL: Record<string, string> = {
  idle: '在线候场',
  listening: '正在听你说',
  thinking: '正在为你安排',
  speaking: '正在播报',
};

const ITEM_TYPE_LABEL: Record<string, string> = {
  requested: '听众点歌',
  replay: '经典回放',
  cached_fallback: '先听老歌',
  autofill: '电台精选',
};

const SOURCE_TYPE_LABEL: Record<string, string> = {
  voice: '语音点歌',
  text: '文字点歌',
  regenerate: '重新制作',
  autofill: '电台精选',
};

const WAIT_POLICY_LABEL: Record<WaitPolicy, string> = {
  wait: '等新歌',
  old_first: '先听老歌',
};

function toFriendlyError(err: unknown, fallback: string): string {
  if (err instanceof RadioApiError) {
    switch (err.code) {
      case 'SESSION_ACTIVE_REQUEST_LIMIT':
        return '你已经有一首歌在制作中啦，等这首完成就能继续点下一首';
      case 'MIC_OCCUPIED':
        return '现在有其他听众正在连麦，稍等片刻就能轮到你';
      case 'SKIP_COOLDOWN':
        return '切歌太快啦，稍微听几秒再切吧';
      case 'STORAGE_HARD_CAP_REACHED':
        return '曲库空间暂时满了，可以先听听电台曲库里的歌';
      case 'REQUEST_NOT_CANCELLABLE':
        return '这首歌已经开始制作啦，暂时没办法取消';
      case 'CACHED_TRACK_NOT_FOUND':
        return '电台曲库里暂时还没找到这首歌';
      default:
        return err.message || fallback;
    }
  }
  return err instanceof Error && err.message ? err.message : fallback;
}

export function App() {
  const sessionId = getClientSessionId();
  const { snapshot, connectionStatus, djState, djTranscript, error: socketError } =
    useRoomSocket(DEFAULT_ROOM_SLUG);
  const audio = useRadioAudio(DEFAULT_ROOM_SLUG);
  const mic = useLiveMic(DEFAULT_ROOM_SLUG);

  const [prompt, setPrompt] = useState('');
  const [showAdvanced, setShowAdvanced] = useState(false);
  const [lyrics, setLyrics] = useState('');
  const [vocalStyle, setVocalStyle] = useState('');
  const [language, setLanguage] = useState('zh');
  const [durationSec, setDurationSec] = useState(60);
  const [submitting, setSubmitting] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  const [lastTicket, setLastTicket] = useState<CreateSongRequestResponse | null>(null);

  const [rightTab, setRightTab] = useState<'queue' | 'history'>('queue');
  const [historyTracks, setHistoryTracks] = useState<TrackDto[]>([]);
  const [historyQuery, setHistoryQuery] = useState('');
  const [historyFilter, setHistoryFilter] = useState<'all' | 'available' | 'evicted'>('all');

  const loadHistory = useCallback(async () => {
    try {
      const res = await radioApi.listTracks(DEFAULT_ROOM_SLUG, {
        q: historyQuery.trim() || undefined,
        audioStatus: historyFilter === 'all' ? undefined : historyFilter,
      });
      setHistoryTracks(res.items);
    } catch {
      // ignore initial fetch error when offline
    }
  }, [historyFilter, historyQuery]);

  useEffect(() => {
    void loadHistory();
  }, [loadHistory, snapshot?.version]);

  useEffect(() => {
    if (lastTicket?.outcome !== 'queued' || !lastTicket.request || !snapshot) return;
    const stillQueued = snapshot.generation_queue.some((r) => r.id === lastTicket.request?.id);
    if (!stillQueued) {
      setLastTicket(null);
    }
  }, [lastTicket, snapshot]);

  const showToast = (message: string) => {
    setToast(message);
    window.setTimeout(() => {
      setToast((prev) => (prev === message ? null : prev));
    }, 4500);
  };

  const handleSubmitRequest = async (e: FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    if (!prompt.trim() || submitting) return;
    setSubmitting(true);
    try {
      const res = await radioApi.submitSongRequest(DEFAULT_ROOM_SLUG, {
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
        showToast(`曲库里刚好有《${res.reused_track.title}》，已经直接安排播放啦`);
      } else if (res.request) {
        showToast(
          `点歌成功！排在第 ${res.request.queue_position ?? '-'} 位，大约还需 ${formatDuration(res.request.eta_seconds)}`,
        );
      }
    } catch (err) {
      showToast(toFriendlyError(err, '点歌没发出去，请稍后再试'));
    } finally {
      setSubmitting(false);
    }
  };

  const handlePolicyChange = async (requestId: string, policy: WaitPolicy) => {
    try {
      const res = await radioApi.setWaitPolicy(DEFAULT_ROOM_SLUG, requestId, policy);
      if (policy === 'old_first' && res.fallback_track) {
        showToast(`先为你放一首《${res.fallback_track.title}》，新歌做好了马上接上`);
      } else {
        showToast(
          policy === 'wait'
            ? '好的，新歌做好前由奈芙尔陪大家聊会儿天'
            : '已切换为先听老歌，新歌继续在后台制作',
        );
      }
    } catch (err) {
      showToast(toFriendlyError(err, '切换失败，请再试一次'));
    }
  };

  const handleCancelRequest = async (requestId: string) => {
    try {
      await radioApi.cancelRequest(DEFAULT_ROOM_SLUG, requestId);
      showToast('已帮你取消这首点歌');
    } catch (err) {
      showToast(toFriendlyError(err, '取消失败，请稍后再试'));
    }
  };

  const handlePlayCached = async (trackId: string) => {
    try {
      const res = await radioApi.playCached(DEFAULT_ROOM_SLUG, trackId);
      showToast(`已将《${res.track.title}》加入播放列表`);
    } catch (err) {
      showToast(toFriendlyError(err, '播放失败，请稍后再试'));
    }
  };

  const handleRegenerate = async (trackId: string) => {
    try {
      const res = await radioApi.regenerateTrack(DEFAULT_ROOM_SLUG, trackId);
      setLastTicket(res);
      showToast('已按原来的风格重新安排制作');
    } catch (err) {
      showToast(toFriendlyError(err, '重新制作失败，请稍后再试'));
    }
  };

  const handlePinToggle = async (track: TrackDto) => {
    try {
      await radioApi.setTrackPinned(DEFAULT_ROOM_SLUG, track.id, !track.is_pinned);
      await loadHistory();
      showToast(!track.is_pinned ? '已加入常驻收藏，这首歌会一直留在这里' : '已取消常驻收藏');
    } catch (err) {
      showToast(toFriendlyError(err, '收藏更新失败，请稍后再试'));
    }
  };

  const currentTrack = snapshot?.current_track ?? null;
  const currentItemLabel = snapshot?.current_item_type
    ? ITEM_TYPE_LABEL[snapshot.current_item_type] ?? snapshot.current_item_type
    : null;
  const micHolder = snapshot?.mic.holder_session_id ?? null;
  const micOccupiedByOther = micHolder !== null && micHolder !== sessionId;
  const isPlaying = audio.isListening && snapshot?.playback_state === 'playing';
  const voiceActive = djState === 'speaking' || djState === 'listening' || mic.isOnMic;
  const progressPct =
    currentTrack && currentTrack.duration_sec > 0
      ? Math.min(100, ((snapshot?.elapsed_seconds ?? 0) / currentTrack.duration_sec) * 100)
      : 0;

  const stageEyebrow =
    snapshot?.playback_state === 'dj_holding'
      ? '奈芙尔陪聊中'
      : snapshot?.playback_state === 'paused'
        ? '电台小憩中'
        : currentTrack
          ? '正在播放'
          : '电台待播中';

  return (
    <div className="radio-page">
      <AmbientBackground active={isPlaying} voiceActive={voiceActive} />
      <div className="radio-shell">
        <header className="top-bar">
          <div className="brand">
            <div className="brand-badge">
              <Radio className="brand-icon" size={19} />
            </div>
            <div>
              <h1>{snapshot?.station.name ?? 'Midnight FM'}</h1>
              <p className="subtitle-sm">24 小时在线的深夜 AI 电台 · 随时点歌，随时和奈芙尔聊聊</p>
            </div>
          </div>

          <div className="top-controls">
            <span className={`pill status-${connectionStatus}`}>
              <span className="status-dot" />
              {connectionStatus === 'connected'
                ? '正在播出'
                : connectionStatus === 'connecting'
                  ? '连接中…'
                  : '重连中…'}
            </span>
            <span className="pill">
              <Users size={14} /> {snapshot?.listener_count ?? 1} 人正在收听
            </span>

            <button
              type="button"
              className={`btn ${audio.isListening ? 'btn-active' : 'btn-primary'}`}
              onClick={() => (audio.isListening ? audio.stopListening() : void audio.startListening())}
            >
              <Headphones size={16} />
              {audio.isListening ? '正在收听' : audio.needsUnlock ? '点击出声' : '开始收听'}
            </button>

            <div className="volume-box">
              <button type="button" className="icon-btn" onClick={audio.toggleMute} aria-label="静音">
                {audio.muted ? <VolumeX size={16} /> : <Volume2 size={16} />}
              </button>
              <input
                type="range"
                min={0}
                max={1}
                step={0.05}
                value={audio.muted ? 0 : audio.volume}
                onChange={(e) => audio.setVolume(Number(e.target.value))}
                aria-label="音量"
              />
            </div>
          </div>
        </header>

        {(toast || socketError || mic.error) && (
          <div className="toast-banner">{toast || mic.error || socketError}</div>
        )}

        <main className="studio-grid">
          <section className="main-stage">
            <div className="card now-playing-card">
              <div className="card-header">
                <span className="eyebrow">{stageEyebrow}</span>
                <div className="playback-actions">
                  {currentTrack && (
                    <button
                      type="button"
                      className={`icon-btn ${currentTrack.is_pinned ? 'pinned' : ''}`}
                      onClick={() => void handlePinToggle(currentTrack)}
                      title="常驻收藏（不会被自动清理）"
                    >
                      <Pin size={16} />
                    </button>
                  )}
                  <button
                    type="button"
                    className="icon-btn"
                    onClick={() =>
                      void (snapshot?.playback_state === 'paused'
                        ? radioApi.resume(DEFAULT_ROOM_SLUG)
                        : radioApi.pause(DEFAULT_ROOM_SLUG))
                    }
                    title={snapshot?.playback_state === 'paused' ? '继续播放' : '暂停'}
                  >
                    {snapshot?.playback_state === 'paused' ? <Play size={16} /> : <Pause size={16} />}
                  </button>
                  <button
                    type="button"
                    className="icon-btn"
                    onClick={() => void radioApi.skip(DEFAULT_ROOM_SLUG)}
                    title="切到下一首"
                  >
                    <SkipForward size={16} />
                  </button>
                </div>
              </div>

              {currentTrack ? (
                <>
                  <h2 className="track-title">{currentTrack.caption || currentTrack.title}</h2>
                  <p className="track-caption">
                    {snapshot?.current_item_type === 'autofill'
                      ? `电台精选 · ${formatDuration(currentTrack.duration_sec)} · ${currentTrack.vocal_style ?? '纯音乐'}`
                      : currentTrack.caption}
                  </p>
                  <div className="tag-row">
                    {currentItemLabel && <span className="tag">{currentItemLabel}</span>}
                    {currentTrack.vocal_style && <span className="tag">{currentTrack.vocal_style}</span>}
                    {currentTrack.bpm && <span className="tag">{currentTrack.bpm} BPM</span>}
                    {currentTrack.tags.map((t) => (
                      <span key={t} className="tag">
                        {t}
                      </span>
                    ))}
                  </div>
                </>
              ) : (
                <div className="empty-stage">
                  <h2>今晚的第一首歌，由你来定</h2>
                  <p>在下面写下你此刻想听的旋律，或者点一下「连麦聊聊」直接告诉奈芙尔。</p>
                </div>
              )}

              <SpectrumCanvas analyser={audio.analyser} active={isPlaying} />

              <div className="progress-wrap">
                <div className="progress-track">
                  <div className="progress-fill" style={{ width: `${progressPct}%` }} />
                </div>
                <div className="progress-times">
                  <span>{formatDuration(snapshot?.elapsed_seconds ?? 0)}</span>
                  <span>{formatDuration(currentTrack?.duration_sec ?? null)}</span>
                </div>
              </div>

              {currentTrack?.lyrics && (
                <div className="lyrics-box">
                  <span className="eyebrow">歌词</span>
                  <pre>{currentTrack.lyrics}</pre>
                </div>
              )}
            </div>

            <div className="card dj-card">
              <div className="dj-left">
                <div className={`dj-orb state-${djState}`}>
                  <span className="orb-ring" />
                  <Sparkles size={20} />
                </div>
                <div>
                  <div className="dj-title-row">
                    <strong>主播 · 奈芙尔</strong>
                    <span className="pill subtle">{DJ_STATE_LABEL[djState] ?? djState}</span>
                  </div>
                  <p className="dj-subtitle">
                    {djTranscript || '想点歌、切歌，或者只是想找人聊聊今晚的心情，点一下连麦就能和奈芙尔说话。'}
                  </p>
                </div>
              </div>

              <div className="dj-right">
                {mic.isOnMic && (
                  <label className="mic-gain-box" title="麦克风输入音量">
                    <span>麦克风</span>
                    <input
                      type="range"
                      min={0}
                      max={2}
                      step={0.05}
                      value={mic.micGain}
                      onChange={(e) => mic.setMicGain(Number(e.target.value))}
                      aria-label="麦克风输入音量"
                    />
                    <span className="mic-gain-value">{Math.round(mic.micGain * 100)}%</span>
                  </label>
                )}
                {mic.isOnMic ? (
                  <button
                    type="button"
                    className="btn btn-danger"
                    onClick={() => void mic.releaseAndStop()}
                  >
                    <MicOff size={16} /> 结束连麦 ({mic.remainingSeconds}s)
                  </button>
                ) : (
                  <button
                    type="button"
                    className="btn btn-primary"
                    disabled={micOccupiedByOther}
                    onClick={() => void mic.acquireAndStart()}
                  >
                    <Mic size={16} />
                    {micOccupiedByOther ? '麦位占用中' : '连麦聊聊'}
                  </button>
                )}
              </div>
            </div>

            <form className="card composer-card" onSubmit={(e) => void handleSubmitRequest(e)}>
              <div className="card-header">
                <span className="eyebrow">点一首歌</span>
                <button
                  type="button"
                  className="link-btn"
                  onClick={() => setShowAdvanced((v) => !v)}
                >
                  {showAdvanced ? '收起定制' : '更多定制（人声 / 歌词 / 时长）'}
                </button>
              </div>

              <div className="composer-row">
                <input
                  type="text"
                  className="text-input"
                  placeholder="说说你想听什么感觉，比如：雨夜里的温暖民谣、轻柔女声…"
                  value={prompt}
                  onChange={(e) => setPrompt(e.target.value)}
                />
                <button type="submit" className="btn btn-primary" disabled={submitting || !prompt.trim()}>
                  <Send size={15} /> {submitting ? '点歌中…' : '发送点歌'}
                </button>
              </div>

              <div className="preset-row">
                {STYLE_PRESETS.map((preset) => (
                  <button
                    key={preset}
                    type="button"
                    className="chip"
                    onClick={() => setPrompt(preset)}
                  >
                    {preset}
                  </button>
                ))}
              </div>

              {showAdvanced && (
                <div className="advanced-grid">
                  <label>
                    人声风格
                    <input
                      type="text"
                      className="text-input"
                      placeholder="比如：温柔女声 / 烟嗓男声 / 纯音乐"
                      value={vocalStyle}
                      onChange={(e) => setVocalStyle(e.target.value)}
                    />
                  </label>
                  <label>
                    语言
                    <select
                      className="text-input"
                      value={language}
                      onChange={(e) => setLanguage(e.target.value)}
                    >
                      <option value="zh">中文</option>
                      <option value="en">英文</option>
                      <option value="ja">日文</option>
                      <option value="instrumental">纯音乐</option>
                    </select>
                  </label>
                  <label>
                    歌曲时长：约 {durationSec} 秒
                    <input
                      type="range"
                      min={30}
                      max={180}
                      step={15}
                      value={durationSec}
                      onChange={(e) => setDurationSec(Number(e.target.value))}
                    />
                  </label>
                  <label className="full-span">
                    写几句歌词（可选）
                    <textarea
                      className="text-input"
                      rows={3}
                      placeholder="留空也没关系，电台会根据你的描述自由作词"
                      value={lyrics}
                      onChange={(e) => setLyrics(e.target.value)}
                    />
                  </label>
                </div>
              )}

              {lastTicket?.outcome === 'queued' && lastTicket.request && (() => {
                const liveReq =
                  snapshot?.generation_queue.find((r) => r.id === lastTicket.request?.id) ??
                  lastTicket.request;
                return (
                  <div className="policy-banner">
                    <div>
                      <strong>
                        你的点歌排在第 {liveReq.queue_position ?? 1} 位 · 大约还需{' '}
                        {formatDuration(liveReq.eta_seconds)}
                      </strong>
                      <p>新歌正在加紧制作中，等待的这会儿想怎么听？</p>
                    </div>
                    <div className="policy-actions">
                      <button
                        type="button"
                        className={`btn ${liveReq.wait_policy === 'wait' ? 'btn-primary' : 'btn-subtle'}`}
                        onClick={() => void handlePolicyChange(liveReq.id, 'wait')}
                      >
                        等新歌，听奈芙尔聊聊
                      </button>
                      <button
                        type="button"
                        className={`btn ${liveReq.wait_policy === 'old_first' ? 'btn-primary' : 'btn-subtle'}`}
                        onClick={() => void handlePolicyChange(liveReq.id, 'old_first')}
                      >
                        先放首老歌垫垫
                      </button>
                    </div>
                  </div>
                );
              })()}
            </form>
          </section>

          <aside className="side-panel card">
            <div className="tabs">
              <button
                type="button"
                className={`tab ${rightTab === 'queue' ? 'active' : ''}`}
                onClick={() => setRightTab('queue')}
              >
                歌单队列 ({(snapshot?.play_queue.length ?? 0) + (snapshot?.generation_queue.length ?? 0)})
              </button>
              <button
                type="button"
                className={`tab ${rightTab === 'history' ? 'active' : ''}`}
                onClick={() => setRightTab('history')}
              >
                电台曲库 ({historyTracks.length})
              </button>
            </div>

            {rightTab === 'queue' ? (
              <div className="queue-sections">
                <div className="sub-section">
                  <span className="eyebrow">接下来播放</span>
                  {snapshot && snapshot.play_queue.length > 0 ? (
                    <ul className="item-list">
                      {snapshot.play_queue.map((item, idx) => (
                        <li key={item.id} className="list-row">
                          <div>
                            <strong>
                              {idx + 1}. {item.track.caption || item.track.title}
                            </strong>
                            <span className="meta">
                              {formatDuration(item.track.duration_sec)} ·{' '}
                              {ITEM_TYPE_LABEL[item.item_type] ?? item.item_type}
                            </span>
                          </div>
                        </li>
                      ))}
                    </ul>
                  ) : (
                    <p className="muted">下一首还没定，随时点一首吧</p>
                  )}
                </div>

                <div className="sub-section">
                  <span className="eyebrow">正在制作的新歌</span>
                  {snapshot && snapshot.generation_queue.length > 0 ? (
                    <ul className="item-list">
                      {snapshot.generation_queue.map((req) => (
                        <li key={req.id} className="list-row">
                          <div className="row-main">
                            <strong>{req.prompt}</strong>
                            <span className="meta">
                              第 {req.queue_position ?? '-'} 位 ·{' '}
                              {req.status === 'generating' ? '制作中' : '排队中'} · 约需{' '}
                              {formatDuration(req.eta_seconds)} ·{' '}
                              {WAIT_POLICY_LABEL[req.wait_policy] ?? req.wait_policy}
                              {req.source_type === 'autofill'
                                ? ` · ${SOURCE_TYPE_LABEL.autofill}`
                                : ''}
                            </span>
                          </div>
                          {req.requester_session_id === sessionId && req.status === 'queued' && (
                            <button
                              type="button"
                              className="icon-btn"
                              title="取消点歌"
                              onClick={() => void handleCancelRequest(req.id)}
                            >
                              <Trash2 size={14} />
                            </button>
                          )}
                        </li>
                      ))}
                    </ul>
                  ) : (
                    <p className="muted">
                      {snapshot && snapshot.play_queue.length > 0
                        ? '下一首已经生成，等当前曲目播完就接上'
                        : '现在没有排队中的新歌，点歌马上就能排上'}
                    </p>
                  )}
                </div>
              </div>
            ) : (
              <div className="history-section">
                <div className="history-filters">
                  <input
                    type="text"
                    className="text-input"
                    placeholder="搜搜歌名或风格…"
                    value={historyQuery}
                    onChange={(e) => setHistoryQuery(e.target.value)}
                  />
                  <select
                    className="text-input compact"
                    value={historyFilter}
                    onChange={(e) =>
                      setHistoryFilter(e.target.value as 'all' | 'available' | 'evicted')
                    }
                  >
                    <option value="all">全部</option>
                    <option value="available">随时可播</option>
                    <option value="evicted">已归档</option>
                  </select>
                </div>

                {historyTracks.length > 0 ? (
                  <ul className="item-list">
                    {historyTracks.map((track) => (
                      <li key={track.id} className="list-row">
                        <div className="row-main">
                          <strong>{track.caption || track.title}</strong>
                          <span className="meta">
                            {formatDuration(track.duration_sec)} · 播过 {track.play_count} 次 ·{' '}
                            {track.audio_status === 'available' ? '随时可播' : '已归档'}
                          </span>
                        </div>
                        <div className="row-actions">
                          <button
                            type="button"
                            className={`icon-btn ${track.is_pinned ? 'pinned' : ''}`}
                            onClick={() => void handlePinToggle(track)}
                            title="常驻收藏（不会被自动清理）"
                          >
                            <Pin size={14} />
                          </button>
                          {track.audio_status === 'available' ? (
                            <button
                              type="button"
                              className="btn btn-xs"
                              onClick={() => void handlePlayCached(track.id)}
                            >
                              <Play size={12} /> 播放
                            </button>
                          ) : (
                            <button
                              type="button"
                              className="btn btn-xs btn-subtle"
                              onClick={() => void handleRegenerate(track.id)}
                            >
                              <RefreshCw size={12} /> 重新制作
                            </button>
                          )}
                        </div>
                      </li>
                    ))}
                  </ul>
                ) : (
                  <p className="muted">曲库还是空的，点一首歌开启今晚的电台吧。</p>
                )}
              </div>
            )}
          </aside>
        </main>
      </div>
    </div>
  );
}

export default App;
