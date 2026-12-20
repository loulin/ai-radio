import { useCallback, useEffect, useRef, useState, type FormEvent, type KeyboardEvent } from 'react';
import { Flag, Heart, LoaderCircle, MoreHorizontal, Search, X } from 'lucide-react';
import { NightDrawer } from '../components/NightDrawer';
import {
  fetchLibrary,
  friendlyErrorCopy,
  makeIdempotencyKey,
  shouldRefreshFlagsFor,
  submitSongRequest,
  type LibraryItem,
  type SongRequestResponse,
} from './api';
import { formatDuration } from './format';
import { interpolateNodes, useI18n, type Translate } from './i18n';
import { cleanLibraryCaption, humanizeVoiceLabel } from './libraryPresentation';
import type { LocalLibraryApi, StoredTrack } from './localLibrary';
import type { ReportTarget } from './ReportDialog';
import { describeRequestOutcome } from './requestOutcome';
import { withGuestSession, type GuestSession } from './session';

const PAGE_SIZE = 30;

type LibraryTab = 'browse' | 'liked' | 'recent';
const TABS: readonly LibraryTab[] = ['browse', 'liked', 'recent'];
const TAB_LABELS: Record<LibraryTab, string> = { browse: 'Browse', liked: 'Liked', recent: 'Recent' };

interface RowTrack {
  id: string;
  title: string;
  caption: string;
  duration_sec: number;
  audio_path: string;
  track_no: number | null;
  vocal_style: string | null;
}

type RequestFeedback =
  | { state: 'done'; response: SongRequestResponse }
  | { state: 'error'; cause: unknown };

interface LibraryDrawerProps {
  apiOrigin: string;
  reportEnabled: boolean;
  /** text_song_request.enabled; when false, every row Request control stays disabled. */
  requestEnabled?: boolean;
  session: GuestSession;
  localLibrary: LocalLibraryApi;
  onClose: () => void;
  onReport: (target: ReportTarget) => void;
  onApiError?: () => void;
}

interface TrackRowProps {
  item: RowTrack;
  testIdPrefix: 'library' | 'liked' | 'recent';
  liked: boolean;
  busy: boolean;
  feedback: RequestFeedback | undefined;
  reportEnabled: boolean;
  requestEnabled: boolean;
  menuOpen: boolean;
  onToggleMenu: () => void;
  onToggleFavourite: (item: RowTrack) => void;
  onRequest: (item: RowTrack) => void;
  onReport: (target: ReportTarget) => void;
  onCloseMenu: () => void;
}

function TrackRow({
  item,
  testIdPrefix,
  liked,
  busy,
  feedback,
  reportEnabled,
  requestEnabled,
  menuOpen,
  onToggleMenu,
  onToggleFavourite,
  onRequest,
  onReport,
  onCloseMenu,
}: TrackRowProps) {
  const { t } = useI18n();
  const caption = cleanLibraryCaption(item.caption);
  const voice = humanizeVoiceLabel(item.vocal_style, t);
  const presentation = feedback?.state === 'done' ? describeRequestOutcome(feedback.response, t) : null;
  const moreLabel = t('More actions for {title}', { title: item.title });
  return (
    <li className="launch-library-item" data-testid={`${testIdPrefix}-item`} data-track-id={item.id}>
      <span className="launch-library-item__no" aria-hidden="true">
        {item.track_no !== null ? item.track_no : '·'}
      </span>
      <div className="launch-library-item__body">
        <h3>{item.title}</h3>
        {caption && <p className="launch-library-item__caption">{caption}</p>}
        <div className="launch-library-item__meta">
          <span className="launch-library-item__duration">{formatDuration(item.duration_sec)}</span>
          {voice && (
            <>
              <span className="launch-library-item__dot" aria-hidden="true">·</span>
              <span className="launch-library-item__voice">{voice}</span>
            </>
          )}
        </div>
        {feedback?.state === 'error' && (
          <p className="launch-library-item__feedback launch-library-item__feedback--error" role="alert" data-testid={`${testIdPrefix}-request-error-${item.id}`}>
            {friendlyErrorCopy(feedback.cause, t)}
          </p>
        )}
        {presentation && feedback?.state === 'done' && (
          <div
            className="launch-library-item__feedback"
            role="status"
            aria-live="polite"
            data-testid={`${testIdPrefix}-request-result-${item.id}`}
            data-outcome={feedback.response.outcome}
            data-queue-position={feedback.response.queue_position ?? ''}
            data-eta-seconds={feedback.response.eta_seconds ?? ''}
          >
            <span className="launch-library-item__feedback-title">{presentation.title}</span>
            {presentation.trackTitle && <span className="launch-library-item__feedback-track">{presentation.trackTitle}</span>}
            <span className="launch-library-item__feedback-copy">{presentation.description}</span>
            {presentation.etaLine && <span className="launch-library-item__feedback-eta">{presentation.etaLine}</span>}
          </div>
        )}
      </div>
      <div className="launch-library-item__actions">
        <button
          type="button"
          className="launch-library-item__request"
          onClick={() => onRequest(item)}
          disabled={busy || !requestEnabled}
          aria-busy={busy || undefined}
          data-testid={`${testIdPrefix}-request-${item.id}`}
        >
          {busy && <LoaderCircle className="launch-spin" size={12} aria-hidden="true" />}
          {busy ? t('Requesting…') : t('Request')}
        </button>
        <button
          type="button"
          className={`launch-library-item__icon${liked ? ' is-liked' : ''}`}
          onClick={() => onToggleFavourite(item)}
          aria-label={t('Like {title}', { title: item.title })}
          aria-pressed={liked}
          data-testid={`${testIdPrefix}-like-${item.id}`}
        >
          <Heart size={15} strokeWidth={1.6} fill={liked ? 'currentColor' : 'none'} aria-hidden="true" />
        </button>
        {reportEnabled && (
          <div className="launch-library-item__overflow" data-library-overflow="true">
            <button
              type="button"
              className="launch-library-item__icon"
              onClick={onToggleMenu}
              aria-label={moreLabel}
              aria-haspopup="menu"
              aria-expanded={menuOpen}
              data-testid={`${testIdPrefix}-more-${item.id}`}
            >
              <MoreHorizontal size={17} strokeWidth={1.5} aria-hidden="true" />
            </button>
            {menuOpen && (
              <div className="launch-library-item__menu" role="menu" aria-label={moreLabel}>
                <button
                  type="button"
                  role="menuitem"
                  className="launch-library-item__report"
                  onClick={() => { onCloseMenu(); onReport({ trackId: item.id, title: item.title }); }}
                  data-testid={`${testIdPrefix}-report-${item.id}`}
                >
                  <Flag size={13} strokeWidth={1.4} aria-hidden="true" />
                  <span>{t('Report')}</span>
                </button>
              </div>
            )}
          </div>
        )}
      </div>
    </li>
  );
}

function countLabel(loaded: number, total: number, query: string, t: Translate): string {
  if (!query) {
    return total === 1
      ? t('{count} song', { count: total })
      : t('{count} songs', { count: total });
  }
  const shown = loaded < total ? `${loaded} of ${total}` : String(total);
  return total === 1
    ? t('{shown} song for “{query}”', { shown, query })
    : t('{shown} songs for “{query}”', { shown, query });
}

export function LibraryDrawer({
  apiOrigin,
  reportEnabled,
  requestEnabled = true,
  session,
  localLibrary,
  onClose,
  onReport,
  onApiError,
}: LibraryDrawerProps) {
  const { t } = useI18n();
  const [activeTab, setActiveTab] = useState<LibraryTab>('browse');
  const [query, setQuery] = useState('');
  const [appliedQuery, setAppliedQuery] = useState('');
  const [items, setItems] = useState<LibraryItem[]>([]);
  const [total, setTotal] = useState(0);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<unknown | null>(null);
  const [loaded, setLoaded] = useState(false);
  const [openMenuId, setOpenMenuId] = useState<string | null>(null);
  const [busyIds, setBusyIds] = useState<string[]>([]);
  const [feedback, setFeedback] = useState<Record<string, RequestFeedback>>({});
  const aliveRef = useRef(true);
  const requestIdRef = useRef(0);
  const busyRef = useRef<Set<string>>(new Set());
  const idempotencyKeysRef = useRef<Map<string, string>>(new Map());
  const onApiErrorRef = useRef(onApiError);
  onApiErrorRef.current = onApiError;

  const load = useCallback(async (q: string, nextOffset: number, append: boolean): Promise<void> => {
    const requestId = requestIdRef.current + 1;
    requestIdRef.current = requestId;
    setLoading(true);
    setError(null);
    try {
      const response = await fetchLibrary(apiOrigin, { q: q || undefined, limit: PAGE_SIZE, offset: nextOffset });
      if (!aliveRef.current || requestIdRef.current !== requestId) return;
      setItems((previous) => (append ? [...previous, ...response.items] : response.items));
      setTotal(response.total);
      setLoaded(true);
    } catch (cause) {
      if (!aliveRef.current || requestIdRef.current !== requestId) return;
      setError(cause);
      if (shouldRefreshFlagsFor(cause)) onApiErrorRef.current?.();
      if (!append) {
        setItems([]);
        setTotal(0);
      }
      setLoaded(true);
    } finally {
      if (aliveRef.current && requestIdRef.current === requestId) setLoading(false);
    }
  }, [apiOrigin]);

  useEffect(() => {
    aliveRef.current = true;
    void load('', 0, false);
    return () => {
      aliveRef.current = false;
      requestIdRef.current += 1;
    };
  }, [load]);

  // Close a row overflow menu on outside press or Escape.
  useEffect(() => {
    if (openMenuId === null) return;
    const onPointerDown = (event: PointerEvent) => {
      const target = event.target;
      if (target instanceof Element && target.closest('[data-library-overflow]')) return;
      setOpenMenuId(null);
    };
    const onKeyDown = (event: globalThis.KeyboardEvent) => {
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopImmediatePropagation();
        setOpenMenuId(null);
      }
    };
    document.addEventListener('pointerdown', onPointerDown);
    document.addEventListener('keydown', onKeyDown, true);
    return () => {
      document.removeEventListener('pointerdown', onPointerDown);
      document.removeEventListener('keydown', onKeyDown, true);
    };
  }, [openMenuId]);

  const handleSearch = (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    const q = query.trim();
    setAppliedQuery(q);
    setOpenMenuId(null);
    void load(q, 0, false);
  };

  const showAll = () => {
    setQuery('');
    setAppliedQuery('');
    void load('', 0, false);
  };

  const requestTrack = useCallback(async (item: RowTrack): Promise<void> => {
    if (busyRef.current.has(item.id)) return;
    busyRef.current.add(item.id);
    setBusyIds(Array.from(busyRef.current));
    setFeedback((previous) => {
      const next = { ...previous };
      delete next[item.id];
      return next;
    });
    let key = idempotencyKeysRef.current.get(item.id);
    if (!key) {
      key = makeIdempotencyKey();
      idempotencyKeysRef.current.set(item.id, key);
    }
    try {
      const response = await withGuestSession(session, () => submitSongRequest(apiOrigin, { track_id: item.id }, key as string));
      if (!aliveRef.current) return;
      idempotencyKeysRef.current.delete(item.id);
      setFeedback((previous) => ({ ...previous, [item.id]: { state: 'done', response } }));
    } catch (cause) {
      if (!aliveRef.current) return;
      if (shouldRefreshFlagsFor(cause)) onApiErrorRef.current?.();
      setFeedback((previous) => ({ ...previous, [item.id]: { state: 'error', cause } }));
    } finally {
      busyRef.current.delete(item.id);
      if (aliveRef.current) setBusyIds(Array.from(busyRef.current));
    }
  }, [apiOrigin, session]);

  const toggleFavourite = useCallback((item: RowTrack) => {
    localLibrary.toggleFavourite(item);
  }, [localLibrary]);

  const selectTab = (tab: LibraryTab) => {
    setOpenMenuId(null);
    setActiveTab(tab);
  };

  const onTabKeyDown = (event: KeyboardEvent<HTMLButtonElement>, index: number) => {
    let nextIndex: number | null = null;
    if (event.key === 'ArrowRight') nextIndex = (index + 1) % TABS.length;
    else if (event.key === 'ArrowLeft') nextIndex = (index - 1 + TABS.length) % TABS.length;
    else if (event.key === 'Home') nextIndex = 0;
    else if (event.key === 'End') nextIndex = TABS.length - 1;
    if (nextIndex === null) return;
    event.preventDefault();
    const next = TABS[nextIndex];
    selectTab(next);
    document.getElementById(`library-tab-${next}`)?.focus();
  };

  const likedIds = new Set(localLibrary.favourites.map((item) => item.id));
  const renderRow = (item: RowTrack, prefix: 'library' | 'liked' | 'recent') => (
    <TrackRow
      key={item.id}
      item={item}
      testIdPrefix={prefix}
      liked={likedIds.has(item.id)}
      busy={busyIds.includes(item.id)}
      feedback={feedback[item.id]}
      reportEnabled={reportEnabled}
      requestEnabled={requestEnabled}
      menuOpen={openMenuId === item.id}
      onToggleMenu={() => setOpenMenuId((current) => (current === item.id ? null : item.id))}
      onToggleFavourite={(row) => toggleFavourite(row)}
      onRequest={(row) => { void requestTrack(row); }}
      onReport={onReport}
      onCloseMenu={() => setOpenMenuId(null)}
    />
  );

  const renderStoredList = (stored: StoredTrack[], prefix: 'liked' | 'recent') => (
    <ul
      className="launch-library-list"
      aria-label={prefix === 'liked' ? t('Liked tracks on this device') : t('Recently played on this device')}
      data-testid={`${prefix}-list`}
    >
      {stored.map((item) => renderRow(item, prefix))}
    </ul>
  );

  return (
    <NightDrawer onClose={onClose} labelledBy="library-drawer-title">
      <div className="night-drawer__top">
        <div className="night-drawer__top-left" />
        <button type="button" className="drawer-close" onClick={onClose} aria-label={t('Close library drawer')}>
          {t('Close')} <X size={15} strokeWidth={1.4} aria-hidden="true" />
        </button>
      </div>
      <div className="night-drawer__scroll" data-testid="library-drawer">
        <header className="drawer-heading">
          <h2 id="library-drawer-title" className="drawer-title">{t('The library')}</h2>
          <p className="drawer-intro launch-library-intro">{t('Every song here is made with AI. Likes and recent plays stay on this device.')}</p>
        </header>

        <div className="launch-library-tabs" role="tablist" aria-label={t('Library views')}>
          {TABS.map((tab, index) => (
            <button
              key={tab}
              type="button"
              id={`library-tab-${tab}`}
              role="tab"
              className={`launch-library-tab${activeTab === tab ? ' is-active' : ''}`}
              aria-selected={activeTab === tab}
              aria-controls={`library-panel-${tab}`}
              tabIndex={activeTab === tab ? 0 : -1}
              onClick={() => selectTab(tab)}
              onKeyDown={(event) => onTabKeyDown(event, index)}
              data-testid={`library-tab-${tab}`}
            >
              {t(TAB_LABELS[tab])}
              {tab === 'liked' && <span className="launch-library-tab__count">{localLibrary.favourites.length}</span>}
              {tab === 'recent' && <span className="launch-library-tab__count">{localLibrary.recent.length}</span>}
            </button>
          ))}
        </div>

        {activeTab === 'browse' && (
          <section role="tabpanel" id="library-panel-browse" aria-labelledby="library-tab-browse" tabIndex={0} data-testid="browse-panel">
            <form className="launch-library-search" role="search" onSubmit={handleSearch}>
              <label htmlFor="library-search" className="sr-only">{t('Search the library')}</label>
              <span className="launch-library-search__icon" aria-hidden="true"><Search size={15} strokeWidth={1.5} /></span>
              <input
                id="library-search"
                type="search"
                className="launch-library-search__input"
                value={query}
                onChange={(event) => setQuery(event.target.value)}
                placeholder={t('Search titles, moods, or words…')}
                data-testid="library-search"
                autoComplete="off"
              />
              <button type="submit" className="launch-library-search__submit" aria-label={t('Search library')}>{t('Search')}</button>
            </form>

            <div className="launch-library-count" aria-live="polite" data-testid="library-count">
              {loading && items.length === 0
                ? t('Searching…')
                : loaded && error === null
                  ? countLabel(items.length, total, appliedQuery, t)
                  : null}
            </div>

            {error !== null && (
              <div className="launch-error launch-library-error" role="alert" data-testid="library-error">
                <p>{friendlyErrorCopy(error, t)}</p>
                <button type="button" className="launch-text-link" onClick={() => void load(appliedQuery, 0, false)}>{t('Try again')}</button>
              </div>
            )}

            {loading && items.length === 0 && (
              <p className="launch-library-loading"><LoaderCircle className="launch-spin" size={15} aria-hidden="true" /> {t('Loading songs…')}</p>
            )}

            {!loading && loaded && error === null && items.length === 0 && (
              <div className="launch-library-empty">
                {appliedQuery ? (
                  <>
                    <p>{t('Nothing matches “{query}” yet.', { query: appliedQuery })}</p>
                    <p>
                      {interpolateNodes(t('Try a different word, or {link}.'), {
                        link: (
                          <button type="button" className="launch-text-link" onClick={showAll}>
                            {t('browse every song')}
                          </button>
                        ),
                      })}
                    </p>
                  </>
                ) : (
                  <p>{t('There are no songs here yet. Come back a little later.')}</p>
                )}
              </div>
            )}

            {items.length > 0 && (
              <ul className="launch-library-list" aria-label={t('Library tracks')} data-testid="library-list">
                {items.map((item) => renderRow(item, 'library'))}
              </ul>
            )}

            {items.length > 0 && items.length < total && (
              <button
                type="button"
                className="launch-btn launch-library-more"
                onClick={() => void load(appliedQuery, items.length, true)}
                disabled={loading}
                data-testid="library-more"
              >
                {loading ? t('Loading…') : t('Show more')}
              </button>
            )}
          </section>
        )}

        {activeTab === 'liked' && (
          <section role="tabpanel" id="library-panel-liked" aria-labelledby="library-tab-liked" tabIndex={0} data-testid="liked-panel">
            <p className="launch-library-scope">{t('Liked songs are saved on this device only.')}</p>
            {localLibrary.favourites.length === 0 ? (
              <div className="launch-library-empty" data-testid="liked-empty">
                <p>{t('No liked songs yet.')}</p>
                <p>{t('Tap the heart on a song to keep it here.')} <button type="button" className="launch-text-link" onClick={() => selectTab('browse')}>{t('Browse the library')}</button></p>
              </div>
            ) : renderStoredList(localLibrary.favourites, 'liked')}
          </section>
        )}

        {activeTab === 'recent' && (
          <section role="tabpanel" id="library-panel-recent" aria-labelledby="library-tab-recent" tabIndex={0} data-testid="recent-panel">
            <div className="launch-library-scope-row">
              <p className="launch-library-scope">{t('Recently played is kept on this device only, up to the last 20 songs.')}</p>
              {localLibrary.recent.length > 0 && (
                <button type="button" className="launch-text-link launch-library-scope__action" onClick={() => localLibrary.clearRecent()} data-testid="recent-clear">{t('Clear')}</button>
              )}
            </div>
            {localLibrary.recent.length === 0 ? (
              <div className="launch-library-empty" data-testid="recent-empty">
                <p>{t('Nothing played yet.')}</p>
                <p>{t("Songs appear here after they've been playing for a few seconds.")} <button type="button" className="launch-text-link" onClick={() => selectTab('browse')}>{t('Browse the library')}</button></p>
              </div>
            ) : renderStoredList(localLibrary.recent, 'recent')}
          </section>
        )}
      </div>
    </NightDrawer>
  );
}
