/// Display formatting helpers for durations, track numbers and counts.
library;

/// Formats `83` as `01:23` and `130` as `02:10` (zero-padded clock style).
///
/// Null, non-finite and negative inputs produce [placeholder].
String formatDuration(num? seconds, {String placeholder = '--:--'}) {
  if (seconds == null || !seconds.isFinite || seconds < 0) return placeholder;
  final total = seconds.floor();
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final secs = total % 60;
  final ss = secs.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:$ss';
  }
  return '${minutes.toString().padLeft(2, '0')}:$ss';
}

/// Compact ETA clock: 0 -> `0:00`, 42 -> `0:42`, 130 -> `2:10`.
///
/// Negative values clamp to `0:00` so the countdown never scrolls below zero.
String formatEta(num? seconds, {String placeholder = '--:--'}) {
  if (seconds == null || !seconds.isFinite) return placeholder;
  final total = seconds < 0 ? 0 : seconds.floor();
  final minutes = total ~/ 60;
  final secs = total % 60;
  return '$minutes:${secs.toString().padLeft(2, '0')}';
}

/// Alias for callers that prefer the explicit name.
String formatEtaSeconds(num? seconds) => formatEta(seconds);

/// Returns `#104` for track number 104 (padded to three digits, matching web).
String formatTrackNo(int trackNo) {
  if (trackNo < 0) return '#$trackNo';
  return '#${trackNo.toString().padLeft(3, '0')}';
}

/// Formats an integer with comma thousands separators (1284 -> `1,284`).
String formatCount(int value) {
  final negative = value < 0;
  final digits = value.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return negative ? '-$buffer' : buffer.toString();
}

/// e.g. `1,284 人在听`.
String formatListenerCount(int count) => '${formatCount(count)} 人在听';

/// e.g. `第 2 位`.
String formatQueuePosition(int position) => '第 $position 位';

/// e.g. `约 0:42` (Eta is optional; keeps the placeholder when unknown).
String formatEtaLabel(num? seconds) {
  if (seconds == null) return '--:--';
  return '约 ${formatEta(seconds)}';
}
