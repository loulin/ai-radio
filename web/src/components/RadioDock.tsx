import { useI18n } from '../i18n';

interface RadioDockProps {
  currentTitle: string | null;
  nextTitle: string | null;
  paused: boolean;
  onOpen: () => void;
}

/** The quiet way back into the queue: a translucent record sitting by the window. */
export function RadioDock({ currentTitle, nextTitle, paused, onOpen }: RadioDockProps) {
  const { t } = useI18n();
  return (
    <div className="radio-dock">
      <div className="radio-dock__peek" aria-hidden="true">
        <span className="radio-dock__eyebrow">{t(paused ? 'PAUSED' : 'NOW PLAYING')}</span>
        <p className="radio-dock__title">{currentTitle ?? t('正在调频')}</p>
        <span className="radio-dock__line" />
        <span className="radio-dock__eyebrow">{t('接下来播放')}</span>
        <p className="radio-dock__next">{nextTitle ?? t('下一首还在路上')}</p>
      </div>
      <button
        type="button"
        className="radio-dock__button"
        onClick={onOpen}
        aria-label={
          currentTitle
            ? t('打开播放列表 · 正在播放 {title}', { title: currentTitle })
            : t('打开播放列表')
        }
      >
        <svg viewBox="0 0 40 40" width="32" height="32" aria-hidden="true">
          <circle cx="20" cy="20" r="15.5" fill="none" stroke="currentColor" strokeOpacity="0.46" strokeWidth="1" />
          <circle cx="20" cy="20" r="11.5" fill="none" stroke="currentColor" strokeOpacity="0.28" strokeWidth="0.8" strokeDasharray="1.5 4.3" />
          <circle cx="20" cy="20" r="6.8" fill="none" stroke="currentColor" strokeOpacity="0.5" strokeWidth="0.9" />
          <circle cx="20" cy="20" r="2.15" fill="#c47a55" />
          <path d="M30.5 10.2 A15 15 0 0 1 34.8 21.5" fill="none" stroke="#c47a55" strokeOpacity="0.85" strokeWidth="1.15" strokeLinecap="round" />
        </svg>
      </button>
    </div>
  );
}
