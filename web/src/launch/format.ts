export function formatTime(seconds: number): string {
  const safe = Number.isFinite(seconds) && seconds > 0 ? seconds : 0;
  const total = Math.floor(safe);
  const minutes = Math.floor(total / 60);
  const rest = total % 60;
  return `${minutes}:${String(rest).padStart(2, '0')}`;
}

export function formatDuration(seconds: number | null | undefined): string {
  if (seconds === null || seconds === undefined || !Number.isFinite(seconds) || seconds <= 0) return '—';
  return formatTime(seconds);
}

export function formatDate(timestamp: number | null, locale = 'en'): string {
  if (timestamp === null) return '—';
  try {
    return new Intl.DateTimeFormat(locale, { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' }).format(new Date(timestamp));
  } catch {
    return new Date(timestamp).toISOString();
  }
}

/** Short, human-friendly reference (last 8 characters, never the full id). */
export function shortReference(id: string): string {
  const trimmed = id.trim();
  return trimmed.length <= 8 ? trimmed : trimmed.slice(-8);
}