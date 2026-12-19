import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import { ChevronDown, LoaderCircle, X } from 'lucide-react';
import { NightDrawer } from '../components/NightDrawer';
import {
  ApiError,
  fetchRequestStatus,
  friendlyErrorCopy,
  makeIdempotencyKey,
  shouldRefreshFlagsFor,
  submitSongRequest,
  type PromptSongRequestPayload,
  type RequestTrackSummary,
  type SongRequestResponse,
} from './api';
import { formatDuration } from './format';
import type { TextSongRequestFlag } from './flags';
import { useI18n } from './i18n';
import { cleanLibraryCaption } from './libraryPresentation';
import { describeRequestOutcome, shouldPollRequest } from './requestOutcome';
import { withGuestSession, type GuestSession } from './session';
import { buildTrackShareUrl, shareOutcomeMessage, shareTrackLink } from './share';

export const REQUEST_POLL_MS = 9000;

const IDEAS = [
  'A slow song for the last train home',
  'Rain on a city window at 3am',
  'Something warm and hopeful for tomorrow',
];

const DURATIONS = [
  { value: '', label: 'No preference' },
  { value: '60', label: 'About 1 minute' },
  { value: '90', label: 'About 1½ minutes' },
  { value: '120', label: 'About 2 minutes' },
  { value: '180', label: 'About 3 minutes' },
];

const POLL_RETRY_COPY = "We couldn't check on your song just now. Trying again in a moment.";
const SHARE_NOTE_MS = 6000;

type PollNote =
  | { kind: 'retry' }
  | { kind: 'cause'; cause: unknown };

interface ShareNote {
  outcome: 'shared' | 'copied' | 'failed';
  url?: string;
}

interface RequestDrawerProps {
  apiOrigin: string;
  webOrigin: string;
  flag: TextSongRequestFlag;
  session: GuestSession;
  onClose: () => void;
  onApiError?: () => void;
  /** Auto-poll cadence for a queued song; overridable for tests. */
  pollMs?: number;
}

export function RequestDrawer({ apiOrigin, webOrigin, session, onClose, onApiError, pollMs = REQUEST_POLL_MS }: RequestDrawerProps) {
  const { t } = useI18n();
  const [prompt, setPrompt] = useState('');
  const [showMore, setShowMore] = useState(false);
  const [style, setStyle] = useState('');
  const [language, setLanguage] = useState('');
  const [duration, setDuration] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<unknown | null>(null);
  const [result, setResult] = useState<SongRequestResponse | null>(null);
  const [pollNote, setPollNote] = useState<PollNote | null>(null);
  const [candidateBusyId, setCandidateBusyId] = useState<string | null>(null);
  const [candidateError, setCandidateError] = useState<unknown | null>(null);
  const [shareNote, setShareNote] = useState<ShareNote | null>(null);
  const idempotencyRef = useRef<string | null>(null);
  const candidateKeyRef = useRef<{ trackId: string; key: string } | null>(null);
  const shareTimerRef = useRef<number | null>(null);
  const aliveRef = useRef(true);
  const resultRef = useRef<HTMLDivElement | null>(null);
  const onApiErrorRef = useRef(onApiError);
  onApiErrorRef.current = onApiError;

  useEffect(() => {
    aliveRef.current = true;
    return () => {
      aliveRef.current = false;
      if (shareTimerRef.current !== null) window.clearTimeout(shareTimerRef.current);
    };
  }, []);

  useEffect(() => {
    if (result && typeof resultRef.current?.scrollIntoView === 'function') {
      resultRef.current.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
    }
  }, [result !== null]);

  const editField = useCallback((setter: (value: string) => void, value: string) => {
    idempotencyRef.current = null;
    setter(value);
  }, []);

  const handleSubmit = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    const trimmed = prompt.trim();
    if (!trimmed || submitting) return;
    const payload: PromptSongRequestPayload = { prompt: trimmed };
    if (style.trim()) payload.vocal_style = style.trim();
    if (language.trim()) payload.language = language.trim();
    const durationValue = Number(duration);
    if (Number.isFinite(durationValue) && durationValue > 0) payload.target_duration_sec = durationValue;
    if (!idempotencyRef.current) idempotencyRef.current = makeIdempotencyKey();
    const key = idempotencyRef.current;
    setSubmitting(true);
    setError(null);
    setPollNote(null);
    setCandidateError(null);
    setShareNote(null);
    setResult(null);
    try {
      const response = await withGuestSession(session, () => submitSongRequest(apiOrigin, payload, key));
      if (!aliveRef.current) return;
      setResult(response);
      idempotencyRef.current = null;
    } catch (cause) {
      if (!aliveRef.current) return;
      setError(cause);
      if (shouldRefreshFlagsFor(cause)) onApiErrorRef.current?.();
    } finally {
      if (aliveRef.current) setSubmitting(false);
    }
  };

  const requestSimilar = async (candidate: RequestTrackSummary): Promise<void> => {
    if (candidateBusyId !== null) return;
    const cached = candidateKeyRef.current;
    const key = cached && cached.trackId === candidate.id ? cached.key : makeIdempotencyKey();
    candidateKeyRef.current = { trackId: candidate.id, key };
    setCandidateBusyId(candidate.id);
    setCandidateError(null);
    try {
      const response = await withGuestSession(session, () => submitSongRequest(apiOrigin, { track_id: candidate.id }, key));
      if (!aliveRef.current) return;
      candidateKeyRef.current = null;
      setResult(response);
      setError(null);
      setPollNote(null);
    } catch (cause) {
      if (!aliveRef.current) return;
      setCandidateError(cause);
      if (shouldRefreshFlagsFor(cause)) onApiErrorRef.current?.();
    } finally {
      if (aliveRef.current) setCandidateBusyId(null);
    }
  };

  const shareResultTrack = async (track: { id: string; title: string }): Promise<void> => {
    const url = buildTrackShareUrl(webOrigin, track.id);
    const outcome = await shareTrackLink({ title: track.title, url, translate: t });
    if (!aliveRef.current || outcome === 'cancelled') return;
    if (outcome === 'shared') setShareNote({ outcome: 'shared' });
    else if (outcome === 'copied') setShareNote({ outcome: 'copied' });
    else setShareNote({ outcome: 'failed', url });
    if (shareTimerRef.current !== null) window.clearTimeout(shareTimerRef.current);
    shareTimerRef.current = window.setTimeout(() => { setShareNote(null); shareTimerRef.current = null; }, SHARE_NOTE_MS);
  };

  const requestId = result?.request_id ?? result?.request?.id ?? null;
  const polling = shouldPollRequest(result);

  // Quiet auto-poll while a song is in the studio; updates the card in place and
  // stops as soon as the request is scheduled or has failed.
  useEffect(() => {
    if (!polling || !requestId) return;
    let cancelled = false;
    let timer: number | null = null;
    const schedule = (delay: number) => {
      if (cancelled) return;
      timer = window.setTimeout(() => { void tick(); }, delay);
    };
    const tick = async () => {
      if (cancelled) return;
      try {
        const next = await withGuestSession(session, () => fetchRequestStatus(apiOrigin, requestId));
        if (cancelled) return;
        setPollNote(null);
        setResult(next);
        if (shouldPollRequest(next)) schedule(pollMs);
      } catch (cause) {
        if (cancelled) return;
        if (shouldRefreshFlagsFor(cause)) onApiErrorRef.current?.();
        if (cause instanceof ApiError && (cause.status === 404 || cause.status === 401)) {
          setPollNote({ kind: 'cause', cause });
          return;
        }
        setPollNote({ kind: 'retry' });
        schedule(pollMs);
      }
    };
    schedule(pollMs);
    return () => {
      cancelled = true;
      if (timer !== null) window.clearTimeout(timer);
    };
  }, [apiOrigin, polling, requestId, session, pollMs]);

  const presentation = result ? describeRequestOutcome(result, t) : null;
  const similarTracks = result?.similar_tracks ?? [];
  const shareableTrack = result?.track ?? null;

  return (
    <NightDrawer onClose={onClose} labelledBy="request-drawer-title">
      <div className="night-drawer__top">
        <div className="night-drawer__top-left" />
        <button type="button" className="drawer-close" onClick={onClose} aria-label={t('Close request drawer')}>
          {t('Close')} <X size={15} strokeWidth={1.4} aria-hidden="true" />
        </button>
      </div>
      <div className="night-drawer__scroll" data-testid="request-drawer">
        <header className="drawer-heading">
          <h2 id="request-drawer-title" className="drawer-title">{t('Request a song')}</h2>
          <p className="drawer-intro">{t("Tell us a mood, a scene, or a feeling. We'll take it from there.")}</p>
        </header>

        <form className="request-form launch-request-form" onSubmit={(event) => void handleSubmit(event)} noValidate>
          <label htmlFor="request-prompt" className="sr-only">{t('What would you like to hear?')}</label>
          <textarea
            id="request-prompt"
            className="request-textarea"
            data-testid="request-prompt"
            value={prompt}
            onChange={(event) => editField(setPrompt, event.target.value.slice(0, 300))}
            placeholder={t('A slow, warm song for the last train home…')}
            rows={4}
            maxLength={300}
            required
          />
          <div className="request-form__foot">
            <span className="request-form__hint"><span data-testid="request-char-count">{prompt.length}</span> / 300</span>
            <button
              type="submit"
              className="request-submit"
              data-testid="request-submit"
              disabled={!prompt.trim() || submitting}
            >
              {submitting && <LoaderCircle className="launch-spin" size={14} aria-hidden="true" />}
              {submitting ? t('Sending…') : t('Send request')}
            </button>
          </div>
        </form>

        <div className="launch-ideas">
          <span className="field-label">{t('A few ideas')}</span>
          <div className="launch-idea-chips">
            {IDEAS.map((idea) => (
              <button
                key={idea}
                type="button"
                className="launch-idea-chip"
                onClick={() => editField(setPrompt, t(idea))}
              >
                {t(idea)}
              </button>
            ))}
          </div>
        </div>

        <button
          type="button"
          className="launch-toggle-more"
          onClick={() => setShowMore((value) => !value)}
          aria-expanded={showMore}
          aria-controls="request-advanced"
          data-testid="request-more"
        >
          {showMore ? t('Fewer options') : t('More options')}
          <ChevronDown size={15} strokeWidth={1.5} aria-hidden="true" className={showMore ? 'launch-toggle-more__chevron is-open' : 'launch-toggle-more__chevron'} />
        </button>

        {showMore && (
          <div className="launch-advanced" id="request-advanced">
            <p className="launch-advanced__note">{t('All optional — they only help shape the song.')}</p>
            <label className="launch-field">
              <span className="field-label">{t('Style or voice')}</span>
              <input
                className="night-input launch-input"
                value={style}
                onChange={(event) => editField(setStyle, event.target.value.slice(0, 60))}
                placeholder={t('Warm female vocal')}
                maxLength={60}
                data-testid="request-style"
              />
            </label>
            <label className="launch-field">
              <span className="field-label">{t('Language')}</span>
              <input
                className="night-input launch-input"
                value={language}
                onChange={(event) => editField(setLanguage, event.target.value.slice(0, 30))}
                placeholder={t('English')}
                maxLength={30}
                data-testid="request-language"
              />
            </label>
            <label className="launch-field launch-field--full">
              <span className="field-label">{t('Length')}</span>
              <select
                className="night-select launch-select"
                value={duration}
                onChange={(event) => editField(setDuration, event.target.value)}
                data-testid="request-duration"
              >
                {DURATIONS.map((item) => (
                  <option key={item.value} value={item.value}>{t(item.label)}</option>
                ))}
              </select>
            </label>
          </div>
        )}

        {error !== null && <p className="launch-error" role="alert" data-testid="request-error">{friendlyErrorCopy(error, t)}</p>}

        {presentation && result && (
          <div
            ref={resultRef}
            className={`launch-result launch-result--${presentation.tone}`}
            role="status"
            aria-live="polite"
            data-testid="request-result"
            data-outcome={result.outcome}
            data-degraded={result.degraded ? 'true' : 'false'}
            data-request-status={result.request?.status ?? ''}
            data-scheduled={presentation.scheduled ? 'true' : 'false'}
            data-failed={presentation.failed ? 'true' : 'false'}
          >
            <h3 data-testid="request-result-title">{presentation.title}</h3>
            <p className="launch-result__description" data-testid="request-result-description">{presentation.description}</p>
            {presentation.trackTitle && (
              <p className="launch-result__track" data-testid="request-result-track">{presentation.trackTitle}</p>
            )}
            {presentation.etaLine && (
              <p className="launch-result__eta" data-testid="request-result-eta">{presentation.etaLine}</p>
            )}
            {pollNote && (
              <p className="launch-result__poll" data-testid="request-poll-note">
                {pollNote.kind === 'retry' ? t(POLL_RETRY_COPY) : friendlyErrorCopy(pollNote.cause, t)}
              </p>
            )}
            {shareableTrack && (
              <div className="launch-result__share">
                <button
                  type="button"
                  className="launch-text-link launch-result__share-button"
                  data-testid="request-share"
                  onClick={() => void shareResultTrack({ id: shareableTrack.id, title: shareableTrack.title })}
                >
                  {t('Share')}
                </button>
                {shareNote && (
                  <span className="launch-result__share-note" role="status" data-testid="request-share-note">
                    {shareOutcomeMessage(shareNote.outcome, t)}{shareNote.url && <> <code data-testid="request-share-url">{shareNote.url}</code></>}
                  </span>
                )}
              </div>
            )}
          </div>
        )}

        {similarTracks.length > 0 && (
          <section className="launch-similar" data-testid="similar-tracks" aria-labelledby="similar-tracks-title">
            <h3 id="similar-tracks-title" className="launch-similar__title">{t('Close picks from the library')}</h3>
            <p className="launch-similar__hint">{t('Pick one to add it to the show.')}</p>
            <ul className="launch-similar__list">
              {similarTracks.map((candidate) => {
                const caption = cleanLibraryCaption(candidate.caption);
                const busy = candidateBusyId === candidate.id;
                return (
                  <li key={candidate.id} className="launch-similar__item" data-testid={`similar-track-${candidate.id}`} data-track-id={candidate.id}>
                    <div className="launch-similar__body">
                      <p className="launch-similar__name">{candidate.title}</p>
                      {caption && <p className="launch-similar__caption">{caption}</p>}
                      <p className="launch-similar__meta">{formatDuration(candidate.duration_sec)}</p>
                    </div>
                    <button
                      type="button"
                      className="launch-similar__request"
                      data-testid={`similar-request-${candidate.id}`}
                      onClick={() => void requestSimilar(candidate)}
                      disabled={candidateBusyId !== null}
                      aria-busy={busy || undefined}
                    >
                      {busy && <LoaderCircle className="launch-spin" size={12} aria-hidden="true" />}
                      {busy ? t('Requesting…') : t('Request')}
                    </button>
                  </li>
                );
              })}
            </ul>
            {candidateError !== null && <p className="launch-error" role="alert" data-testid="similar-error">{friendlyErrorCopy(candidateError, t)}</p>}
          </section>
        )}

        <p className="launch-drawer-fineprint">
          {t("Requests are text only. Everything on Midnight FM is made with AI and may be broadcast publicly — please don't include personal details.")}
        </p>
      </div>
    </NightDrawer>
  );
}
