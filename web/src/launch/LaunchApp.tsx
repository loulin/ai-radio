import { useCallback, useEffect, useRef, useState } from 'react';
import {
  loadBootstrap,
  type BootstrapConfig,
  type BootstrapSnapshot,
} from './bootstrap';
import {
  FlagsClient,
  FlagsSync,
  effectiveMaintenance,
  effectiveRelease,
  effectiveRequiresUpdate,
  type FlagsMaintenance,
  type FlagsRelease,
  type FlagsSnapshot,
} from './flags';
import { useI18n } from './i18n';
import { LegalPage } from './LegalPage';
import { RadioRoom } from './RadioRoom';
import { parseShareTrackParam } from './share';
import './launch.css';

type RouteKind = 'home' | 'privacy' | 'terms' | 'not-found';

function readPathname(): string {
  if (typeof window === 'undefined') return '/';
  return window.location.pathname;
}

function normalizeRoute(pathname: string): RouteKind {
  const cleaned = pathname.replace(/\/+$/, '').toLowerCase();
  if (cleaned === '' || cleaned === '/index.html') return 'home';
  if (cleaned === '/privacy' || cleaned === '/privacy/index.html') return 'privacy';
  if (cleaned === '/terms' || cleaned === '/terms/index.html') return 'terms';
  return 'not-found';
}

function readShareTrack(): string | null {
  if (typeof window === 'undefined') return null;
  return parseShareTrackParam(window.location.search);
}

function Wordmark() {
  const { t } = useI18n();
  return (
    <span className="wordmark launch-wordmark" aria-label="Midnight FM">
      <span className="wordmark__name">MIDNIGHT <span className="wordmark__fm">FM</span></span>
      <span className="wordmark__tagline">{t('A RADIO FOR THE HOURS BETWEEN')}</span>
    </span>
  );
}

function Splash() {
  const { t } = useI18n();
  return (
    <div className="launch-splash" data-testid="launch-splash" role="status" aria-live="polite">
      <Wordmark />
      <p className="launch-splash__line"><span className="launch-splash__dot" aria-hidden="true" /> {t('Tuning in…')}</p>
      <noscript>{t('Midnight FM needs JavaScript to play.')}</noscript>
    </div>
  );
}

interface GateProps {
  kind: 'maintenance' | 'update';
  config: BootstrapConfig;
  maintenance: FlagsMaintenance;
  release: FlagsRelease;
}

function GateScreen({ kind, config, maintenance, release }: GateProps) {
  const { t } = useI18n();
  const isMaintenance = kind === 'maintenance';
  const storeLinks = isMaintenance
    ? []
    : [
        release.ios_store_url ? { label: t('Open the App Store'), url: release.ios_store_url } : null,
        release.android_store_url ? { label: t('Open Google Play'), url: release.android_store_url } : null,
      ].filter((link): link is { label: string; url: string } => link !== null);
  return (
    <div className="launch-gate" data-testid={isMaintenance ? 'maintenance-gate' : 'update-gate'}>
      <div className="launch-gate__inner">
        <Wordmark />
        <span className="launch-rule" aria-hidden="true" />
        <h1>{isMaintenance ? t('The station is taking a little break.') : t('A newer version is ready.')}</h1>
        <p className="launch-gate__copy">
          {isMaintenance
            ? maintenance.message || t('Midnight FM is resting for a moment and will return shortly.')
            : t('This version of Midnight FM is no longer supported. Refresh the page to keep listening.')}
        </p>
        <p className="launch-gate__hint">
          {isMaintenance
            ? t('This page will reopen on its own.')
            : t('Latest version {version}. Refresh this page to load it.', { version: release.latest_version ?? '' })}
        </p>
        {!isMaintenance && (
          <button type="button" className="launch-text-link launch-gate__refresh" onClick={() => window.location.reload()}>
            {t('Refresh the page')}
          </button>
        )}
        {storeLinks.length > 0 && (
          <p className="launch-gate__stores" data-testid="update-store-links">
            {storeLinks.map((link, index) => (
              <span key={link.url}>
                {index > 0 && <span aria-hidden="true"> · </span>}
                <a href={link.url} target="_blank" rel="noopener noreferrer">{link.label}</a>
              </span>
            ))}
          </p>
        )}
        <p className="launch-gate__legal">
          <a href={config.legal.privacy_url}>{t('Privacy')}</a> · <a href={config.legal.terms_url}>{t('Terms')}</a> · <a href={`mailto:${config.legal.support_email}`}>{config.legal.support_email}</a>
        </p>
      </div>
    </div>
  );
}

function NotFound() {
  const { t } = useI18n();
  return (
    <div className="launch-gate" data-testid="not-found">
      <div className="launch-gate__inner">
        <Wordmark />
        <span className="launch-rule" aria-hidden="true" />
        <h1>{t('This frequency is empty.')}</h1>
        <p className="launch-gate__copy">{t("The page you were looking for isn't on the dial.")}</p>
        <a className="launch-btn launch-btn--primary" href="/">{t('Back to the radio')}</a>
      </div>
    </div>
  );
}

export function LaunchApp() {
  const { t } = useI18n();
  const [snapshot, setSnapshot] = useState<BootstrapSnapshot | null>(null);
  const [pathname, setPathname] = useState<string>(() => readPathname());
  const [shareTrack, setShareTrack] = useState<string | null>(() => readShareTrack());
  const [flagsSnapshot, setFlagsSnapshot] = useState<FlagsSnapshot | null>(null);
  const [entered, setEntered] = useState(false);
  const syncRef = useRef<FlagsSync | null>(null);

  useEffect(() => {
    let alive = true;
    void loadBootstrap().then((result) => {
      if (alive) setSnapshot(result);
    });
    return () => { alive = false; };
  }, []);

  useEffect(() => {
    const onPopState = () => {
      setPathname(readPathname());
      setShareTrack(readShareTrack());
    };
    window.addEventListener('popstate', onPopState);
    return () => window.removeEventListener('popstate', onPopState);
  }, []);

  const apiOrigin = snapshot?.config.api_origin ?? null;

  // One silent flags sync for the whole app. It lives above the gates, so it keeps
  // running while maintenance or an update notice is showing and closes the gate
  // automatically as soon as the server clears it.
  useEffect(() => {
    if (!apiOrigin) return;
    const client = new FlagsClient({ apiOrigin });
    const sync = new FlagsSync({ client, onSnapshot: setFlagsSnapshot });
    syncRef.current = sync;
    void sync.start();
    return () => {
      if (syncRef.current === sync) syncRef.current = null;
      sync.stop();
    };
  }, [apiOrigin]);

  const refreshFlags = useCallback(() => {
    void syncRef.current?.refreshNow('debug');
  }, []);

  const handleApiError = useCallback(() => {
    void syncRef.current?.refreshNow('api-error');
  }, []);

  const handleEnter = useCallback(() => setEntered(true), []);

  const handleDismissShareTrack = useCallback(() => {
    if (typeof window === 'undefined') return;
    const url = new URL(window.location.href);
    url.searchParams.delete('track');
    const next = `${url.pathname}${url.search}${url.hash}`;
    window.history.pushState(null, '', next === '' ? '/' : next);
    setPathname(readPathname());
    setShareTrack(readShareTrack());
  }, []);

  const route = normalizeRoute(pathname);
  const flagsConfig = flagsSnapshot?.config ?? null;
  const maintenance = snapshot ? effectiveMaintenance(flagsConfig, snapshot.config) : null;
  const release = snapshot ? effectiveRelease(flagsConfig, snapshot.config) : null;
  const updateNeeded = snapshot ? effectiveRequiresUpdate(flagsConfig, snapshot.config) : false;
  const gateKind: 'maintenance' | 'update' | null = maintenance?.enabled ? 'maintenance' : updateNeeded ? 'update' : null;

  // Keep a small, serialisable snapshot for acceptance / e2e checks (also on gates).
  useEffect(() => {
    if (!snapshot) return;
    const host = window as unknown as { __launchDebug?: Record<string, unknown> };
    const existing = host.__launchDebug ?? {};
    const next: Record<string, unknown> = {
      ...existing,
      bootstrap: snapshot.config,
      bootstrapSource: snapshot.source,
      flags: flagsSnapshot,
      refreshFlags,
    };
    const activeGate = effectiveMaintenance(flagsSnapshot?.config, snapshot.config).enabled
      || effectiveRequiresUpdate(flagsSnapshot?.config, snapshot.config);
    if (activeGate) {
      delete next.player;
      delete next.audio;
      delete next.entered;
    }
    host.__launchDebug = next;
  }, [snapshot, flagsSnapshot, refreshFlags]);

  // RadioRoom owns the title once the room is mounted (welcome / on-air / landing).
  useEffect(() => {
    if (route === 'privacy') document.title = `${t('Privacy Policy')} — Midnight FM`;
    else if (route === 'terms') document.title = `${t('Terms of Use')} — Midnight FM`;
    else if (route === 'not-found') document.title = t('Midnight FM — The Quiet Frequency');
    else if (gateKind === 'maintenance') document.title = t('Midnight FM — Back shortly');
    else if (gateKind === 'update') document.title = t('Midnight FM — A newer version is ready');
    else if (!snapshot) document.title = t('Midnight FM — The Quiet Frequency');
  }, [route, gateKind, snapshot, t]);

  if (!snapshot) return <Splash />;

  const { config, source } = snapshot;

  if (route === 'privacy' || route === 'terms') {
    return <LegalPage kind={route} config={config} />;
  }
  if (route === 'not-found') return <NotFound />;
  if (gateKind === 'maintenance' && maintenance) {
    return <GateScreen kind="maintenance" config={config} maintenance={maintenance} release={release ?? { min_supported_version: config.min_supported_version, latest_version: config.latest_version }} />;
  }
  if (gateKind === 'update') {
    return <GateScreen kind="update" config={config} maintenance={maintenance ?? { enabled: false, message: '' }} release={release ?? { min_supported_version: config.min_supported_version, latest_version: config.latest_version }} />;
  }

  return (
    <RadioRoom
      config={config}
      bootstrapSource={source}
      flagsSnapshot={flagsSnapshot}
      entered={entered}
      onEnter={handleEnter}
      onApiError={handleApiError}
      onRefreshFlags={refreshFlags}
      shareTrackParam={shareTrack}
      onDismissShareTrack={handleDismissShareTrack}
    />
  );
}
