import 'package:ai_radio/src/core/format/format.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatDuration', () {
    test('formats clock style with zero-padded minutes', () {
      expect(formatDuration(83), '01:23');
      expect(formatDuration(0), '00:00');
      expect(formatDuration(130), '02:10');
      expect(formatDuration(59), '00:59');
      expect(formatDuration(3599), '59:59');
      expect(formatDuration(3600), '1:00:00');
      expect(formatDuration(83.9), '01:23');
    });

    test('handles null, negative and non-finite values', () {
      expect(formatDuration(null), '--:--');
      expect(formatDuration(-1), '--:--');
      expect(formatDuration(double.nan), '--:--');
      expect(formatDuration(double.infinity), '--:--');
      expect(formatDuration(null, placeholder: '待定'), '待定');
    });
  });

  group('formatEta', () {
    test('formats compact ETA clock and clamps negatives to zero', () {
      expect(formatEta(0), '0:00');
      expect(formatEta(42), '0:42');
      expect(formatEta(130), '2:10');
      expect(formatEta(-42), '0:00');
      expect(formatEta(null), '--:--');
      expect(formatEtaSeconds(42), '0:42');
    });
  });

  test('formatTrackNo keeps track number distinct from queue positions', () {
    expect(formatTrackNo(104), '#104');
    expect(formatTrackNo(4), '#004');
    expect(formatTrackNo(1234), '#1234');
    expect(formatTrackNo(0), '#000');
  });

  test('formatCount adds thousands separators', () {
    expect(formatCount(0), '0');
    expect(formatCount(999), '999');
    expect(formatCount(1284), '1,284');
    expect(formatCount(1000000), '1,000,000');
    expect(formatCount(-12345), '-12,345');
    expect(formatListenerCount(1284), '1,284 人在听');
    expect(formatQueuePosition(2), '第 2 位');
    expect(formatEtaLabel(42), '约 0:42');
    expect(formatEtaLabel(null), '--:--');
  });
}
