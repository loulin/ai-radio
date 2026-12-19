import { useEffect, useState } from 'react';
import { LoaderCircle } from 'lucide-react';
import { ApiError, fetchTrack, friendlyErrorCopy, shouldRefreshFlagsFor, type LibraryItem } from './api';
import { formatDuration } from './format';
import { useI18n, type Translate } from './i18n';
import { cleanLibraryCaption, humanizeVoiceLabel } from './libraryPresentation';
import { withGuestSession, type GuestSession } from './session';
import { isTrackUuid } from './share';

type LandingState =
  | { status: 'loading' }
  | { status: 'ready'; track: LibraryItem }
  | { status: 'error'; error: unknown | null; invalidLink: boolean };

interface TrackLandingProps {
  apiOrigin: string;
  session: GuestSession;
  rawTrackId: string;
  /** True when the live station is currently playing this exact track. */
  onAirNow: boolean;
  /** True once the player knows what is on the station (live or backup). */
  timelineKnown: boolean;
  onListen: () => void;
  onApiError?: () => void;
}

function landingErrorMessage(state: { error: unknown | null; invalidLink: boolean }, t: Translate): string {
  if (state.invalidLink) return t("This link doesn't point to a track.");
  if (state.error instanceof ApiError) {
    if (state.error.code === 'TRACK_NOT_FOUND' || state.error.status === 404) {
      return t("This track isn't on the station anymore. The live radio keeps playing.");
    }
    return friendlyErrorCopy(state.error, t);
  }
  return friendlyErrorCopy(state.error, t);
}

/** Share landing for /?track=<uuid>: resolves the track even after it has left the air. */
export function TrackLanding({
  apiOrigin,
  session,
  rawTrackId,
  onAirNow,
  timelineKnown,
  onListen,
  onApiError,
}: TrackLandingProps) {
  const { t } = useI18n();
  const [landing, setLanding] = useState<LandingState>({ status: 'loading' });

  useEffect(() => {
    let alive = true;
    if (!isTrackUuid(rawTrackId)) {
      setLanding({ status: 'error', error: null, invalidLink: true });
      return () => { alive = false; };
    }
    setLanding({ status: 'loading' });
    void withGuestSession(session, () => fetchTrack(apiOrigin, rawTrackId))
      .then((track) => {
        if (alive) setLanding({ status: 'ready', track });
      })
      .catch((error: unknown) => {
        if (!alive) return;
        if (shouldRefreshFlagsFor(error)) onApiError?.();
        setLanding({ status: 'error', error, invalidLink: false });
      });
    return () => { alive = false; };
  }, [apiOrigin, onApiError, rawTrackId, session]);

  useEffect(() => {
    document.title = landing.status === 'ready'
      ? `${landing.track.title} — Midnight FM`
      : t('Midnight FM — The Quiet Frequency');
  }, [landing, t]);

  const track = landing.status === 'ready' ? landing.track : null;
  const caption = track ? cleanLibraryCaption(track.caption) : '';
  const voice = track ? humanizeVoiceLabel(track.vocal_style, t) : null;

  return (
    <main className="launch-main launch-landing" data-testid="track-landing" data-state={landing.status}>
      <div className="launch-landing__inner">
        <span className="launch-rule" aria-hidden="true" />

        {landing.status === 'loading' && (
          <p className="launch-landing__loading" role="status" data-testid="landing-loading">
            <LoaderCircle className="launch-spin" size={16} aria-hidden="true" /> {t('Finding that track…')}
          </p>
        )}

        {landing.status === 'error' && (
          <>
            <p className="launch-landing__eyebrow">{t('Shared track')}</p>
            <h1 className="launch-landing__title" data-testid="landing-error-title">{t("We couldn't find that track.")}</h1>
            <p className="launch-landing__error" role="alert" data-testid="landing-error">{landingErrorMessage(landing, t)}</p>
          </>
        )}

        {track && (
          <>
            <p className="launch-landing__eyebrow">{t('Shared track')}</p>
            <h1 className="launch-landing__title" data-testid="landing-title">{track.title}</h1>
            {caption && <p className="launch-landing__caption" data-testid="landing-caption">{caption}</p>}
            <div className="launch-landing__meta">
              <span>{formatDuration(track.duration_sec)}</span>
              {voice && (<> <span aria-hidden="true">·</span> <span>{voice}</span></>)}
            </div>
            {onAirNow && (
              <p className="launch-landing__badge" data-testid="landing-on-air">
                <span className="launch-landing__badge-dot" aria-hidden="true" /> {t('On air now.')}
              </p>
            )}
            {!onAirNow && timelineKnown && (
              <p className="launch-landing__note" data-testid="landing-off-air">{t('Not on air right now. The station is still broadcasting.')}</p>
            )}
            <p className="launch-ai-line launch-landing__ai">{t('AI-generated music')}</p>
          </>
        )}

        <div className="launch-landing__cta">
          <button
            type="button"
            className="launch-btn launch-btn--primary"
            data-testid="landing-listen"
            onClick={onListen}
          >
            {t('Listen live')}
          </button>
          <span className="launch-landing__cta-note">{t("Hear what's on the station now.")}</span>
        </div>
      </div>
    </main>
  );
}
