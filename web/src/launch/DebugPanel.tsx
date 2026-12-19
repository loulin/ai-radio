import type { FlagsSnapshot } from './flags';
import type { PlayerState } from './useTimelinePlayer';
import { formatDate } from './format';

interface DebugPanelProps {
  flags: FlagsSnapshot | null;
  player: PlayerState;
  onRefresh: () => void;
}

/** Diagnostics are only rendered with ?debug=1. Never part of the normal station UI. */
export function DebugPanel({ flags, player, onRefresh }: DebugPanelProps) {
  const config = flags?.config ?? null;
  return (
    <details className="launch-debug" data-testid="debug-panel">
      <summary>Diagnostics</summary>
      <dl>
        <div><dt>Flags version</dt><dd>{config ? `v${config.flags_version}` : '—'}</dd></div>
        <div><dt>Source</dt><dd>{flags ? `${flags.source}${flags.notModified ? ' (304)' : ''}${flags.ignoredOlder ? ' (older ignored)' : ''}` : '—'}</dd></div>
        <div><dt>Fetched</dt><dd>{formatDate(flags?.fetchedAt ?? null)}</dd></div>
        <div><dt>TTL</dt><dd>{config ? `${config.ttl_sec}s` : '—'}</dd></div>
        <div><dt>Model</dt><dd>{config?.model_provider ?? '—'}</dd></div>
        <div><dt>Schedule version</dt><dd>{player.scheduleVersion ?? '—'}</dd></div>
        <div><dt>RTT</dt><dd>{player.rttMs !== null ? `${Math.round(player.rttMs)}ms` : '—'}</dd></div>
        <div><dt>Sync error</dt><dd>{flags?.error ?? 'none'}</dd></div>
        <div><dt>Maintenance</dt><dd>{config?.maintenance ? String(config.maintenance.enabled) : 'bootstrap'}</dd></div>
        <div><dt>Release</dt><dd>{config?.release ? `${config.release.min_supported_version ?? '—'} / ${config.release.latest_version ?? '—'}` : 'bootstrap'}</dd></div>
      </dl>
      <button type="button" onClick={onRefresh}>Refresh settings</button>
    </details>
  );
}
