import type { FlagsSnapshot } from './flags';
import type { PlayerState } from './useTimelinePlayer';
import { formatDate } from './format';
import { useI18n } from './i18n';

interface DebugPanelProps {
  flags: FlagsSnapshot | null;
  player: PlayerState;
  onRefresh: () => void;
}

/** Diagnostics are only rendered with ?debug=1. Never part of the normal station UI. */
export function DebugPanel({ flags, player, onRefresh }: DebugPanelProps) {
  const { t, locale } = useI18n();
  const config = flags?.config ?? null;
  return (
    <details className="launch-debug" data-testid="debug-panel">
      <summary>{t('Diagnostics')}</summary>
      <dl>
        <div><dt>{t('Flags version')}</dt><dd>{config ? `v${config.flags_version}` : '—'}</dd></div>
        <div><dt>{t('Source')}</dt><dd>{flags ? `${flags.source}${flags.notModified ? ` ${t('(304)')}` : ''}${flags.ignoredOlder ? ` ${t('(older ignored)')}` : ''}` : '—'}</dd></div>
        <div><dt>{t('Fetched')}</dt><dd>{formatDate(flags?.fetchedAt ?? null, locale)}</dd></div>
        <div><dt>{t('TTL')}</dt><dd>{config ? `${config.ttl_sec}s` : '—'}</dd></div>
        <div><dt>{t('Model')}</dt><dd>{config?.model_provider ?? '—'}</dd></div>
        <div><dt>{t('Schedule version')}</dt><dd>{player.scheduleVersion ?? '—'}</dd></div>
        <div><dt>{t('RTT')}</dt><dd>{player.rttMs !== null ? `${Math.round(player.rttMs)}ms` : '—'}</dd></div>
        <div><dt>{t('Sync error')}</dt><dd>{flags?.error ?? t('none')}</dd></div>
        <div><dt>{t('Maintenance')}</dt><dd>{config?.maintenance ? String(config.maintenance.enabled) : t('bootstrap')}</dd></div>
        <div><dt>{t('Release')}</dt><dd>{config?.release ? `${config.release.min_supported_version ?? '—'} / ${config.release.latest_version ?? '—'}` : t('bootstrap')}</dd></div>
      </dl>
      <button type="button" onClick={onRefresh}>{t('Refresh settings')}</button>
    </details>
  );
}
