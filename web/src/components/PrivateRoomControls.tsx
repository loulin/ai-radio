import { useEffect, useState } from 'react';
import { useI18n, type MessageKey } from '../i18n';
import type {
  AmbientSoundPreset,
  PersonaPreset,
  RoomSettingsDto,
  RoomSettingsPatch,
} from '../types/radio';

interface PrivateRoomControlsProps {
  settings: RoomSettingsDto;
  onPatch: (patch: RoomSettingsPatch) => void;
}

const AMBIENT_OPTIONS: Array<{ id: AmbientSoundPreset; labelKey: MessageKey }> = [
  { id: 'none', labelKey: '关闭' },
  { id: 'rain', labelKey: '窗外雨声' },
  { id: 'cafe', labelKey: '深夜咖啡馆' },
  { id: 'train', labelKey: '夜行列车' },
  { id: 'white_noise', labelKey: '柔白噪音' },
];

const PERSONA_OPTIONS: Array<{ id: PersonaPreset; labelKey: MessageKey }> = [
  { id: 'late_night_companion', labelKey: '深夜树洞' },
  { id: 'casual_friend', labelKey: '轻松搭子' },
  { id: 'focus_buddy', labelKey: '专注自习' },
  { id: 'sleep_whisper', labelKey: '温柔哄睡' },
];

const VOICE_OPTIONS: Array<{ value: string; labelKey: MessageKey }> = [
  { value: '', labelKey: '默认 · 暖暖' },
  { value: '暖暖', labelKey: '暖暖 · 温暖女声' },
  { value: '奈芙尔', labelKey: '奈芙尔 · 陪伴感' },
  { value: '沐夏', labelKey: '沐夏 · 清新活泼' },
  { value: '御姐', labelKey: '御姐 · 深夜成熟' },
  { value: '温柔男声', labelKey: '温柔男声 · 治愈' },
  { value: '大叔', labelKey: '大叔 · 爵士磁性' },
];

const DUCKING_OPTIONS: Array<{ db: number; labelKey: MessageKey }> = [
  { db: -6, labelKey: '轻一点 · -6dB' },
  { db: -14, labelKey: '刚刚好 · -14dB' },
  { db: -24, labelKey: '深一些 · -24dB' },
];

const SLEEP_TIMER_OPTIONS = [0, 15, 30, 60];

function formatRemaining(endsAtIso: string | null, nowMs: number): string | null {
  if (!endsAtIso) return null;
  const diffSec = Math.max(0, Math.floor((Date.parse(endsAtIso) - nowMs) / 1000));
  if (diffSec <= 0) return null;
  const mins = Math.floor(diffSec / 60);
  const secs = diffSec % 60;
  return `${mins}:${String(secs).padStart(2, '0')}`;
}

export function PrivateRoomControls({ settings, onPatch }: PrivateRoomControlsProps) {
  const { t } = useI18n();
  const [nowMs, setNowMs] = useState(Date.now());

  useEffect(() => {
    if (!settings.sleep_timer_ends_at) return;
    const id = window.setInterval(() => setNowMs(Date.now()), 1000);
    return () => window.clearInterval(id);
  }, [settings.sleep_timer_ends_at]);

  const remaining = formatRemaining(settings.sleep_timer_ends_at, nowMs);

  return (
    <div className="sound-field">
      <section className="sound-field__section">
        <div className="sound-field__head">
          <span className="sound-field__label">{t('音乐声音')}</span>
          <span className="sound-field__value">{Math.round(settings.music_volume * 100)}%</span>
        </div>
        <input
          className="night-range"
          type="range"
          min="0"
          max="1"
          step="0.05"
          value={settings.music_volume}
          onChange={(event) => onPatch({ music_volume: Number(event.target.value) })}
          aria-label={t('背景音乐音量')}
        />
      </section>

      <section className="sound-field__section">
        <div className="sound-field__head">
          <span className="sound-field__label">{t('暖暖的声音')}</span>
          <span className="sound-field__value">{Math.round(settings.dj_volume * 100)}%</span>
        </div>
        <input
          className="night-range"
          type="range"
          min="0"
          max="1"
          step="0.05"
          value={settings.dj_volume}
          onChange={(event) => onPatch({ dj_volume: Number(event.target.value) })}
          aria-label={t('主播人声音量')}
        />
      </section>

      <section className="sound-field__section">
        <span className="sound-field__label">{t('说话时，音乐退后')}</span>
        <div className="choice-row">
          {DUCKING_OPTIONS.map((option) => (
            <button
              key={option.db}
              type="button"
              className={`choice ${Math.round(settings.ducking_db) === option.db ? 'is-active' : ''}`}
              onClick={() => onPatch({ ducking_db: option.db })}
            >
              {t(option.labelKey)}
            </button>
          ))}
        </div>
      </section>

      <section className="sound-field__section">
        <div className="sound-field__head">
          <span className="sound-field__label">{t('窗外的环境底噪')}</span>
          {settings.ambient_sound !== 'none' && (
            <span className="sound-field__value">{Math.round(settings.ambient_volume * 100)}%</span>
          )}
        </div>
        <div className="choice-row">
          {AMBIENT_OPTIONS.map((option) => (
            <button
              key={option.id}
              type="button"
              className={`choice ${settings.ambient_sound === option.id ? 'is-active' : ''}`}
              onClick={() => onPatch({ ambient_sound: option.id })}
            >
              {t(option.labelKey)}
            </button>
          ))}
        </div>
        {settings.ambient_sound !== 'none' && (
          <input
            className="night-range night-range--quiet"
            type="range"
            min="0.05"
            max="1"
            step="0.05"
            value={settings.ambient_volume}
            onChange={(event) => onPatch({ ambient_volume: Number(event.target.value) })}
            aria-label={t('环境底噪音效音量')}
          />
        )}
      </section>

      <section className="sound-field__section">
        <span className="sound-field__label">{t('今夜，暖暖怎样陪你')}</span>
        <div className="choice-row">
          {PERSONA_OPTIONS.map((option) => (
            <button
              key={option.id}
              type="button"
              className={`choice ${settings.persona_preset === option.id ? 'is-active' : ''}`}
              onClick={() => onPatch({ persona_preset: option.id })}
            >
              {t(option.labelKey)}
            </button>
          ))}
        </div>
      </section>

      <section className="sound-field__section sound-field__section--split">
        <label className="sound-field__select">
          <span className="sound-field__label">{t('主播音色')}</span>
          <select
            className="night-select"
            value={settings.dj_voice ?? ''}
            onChange={(event) => onPatch({ dj_voice: event.target.value || null })}
          >
            {VOICE_OPTIONS.map((option) => (
              <option key={option.value} value={option.value}>
                {t(option.labelKey)}
              </option>
            ))}
          </select>
        </label>
      </section>

      <section className="sound-field__section">
        <div className="sound-field__head">
          <span className="sound-field__label">{t('睡眠定时')}</span>
          {remaining && (
            <span className="sound-field__value">
              {t('还剩 {time} 后暂停', { time: remaining })}
            </span>
          )}
        </div>
        <div className="choice-row">
          {SLEEP_TIMER_OPTIONS.map((mins) => (
            <button
              key={mins}
              type="button"
              className={`choice ${mins === 0 && !remaining ? 'is-active' : ''}`}
              onClick={() => onPatch({ sleep_timer_minutes: mins })}
            >
              {mins === 0 ? t('关闭') : t('{mins} 分钟', { mins })}
            </button>
          ))}
        </div>
      </section>
    </div>
  );
}
