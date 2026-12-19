import 'dart:typed_data';

import 'package:ai_radio/src/core/audio/pcm_ring_buffer.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List frames(int firstFrameId, int count) {
  final bytes = Uint8List(count * PcmFormat.bytesPerFrame);
  for (var frame = 0; frame < count; frame++) {
    final id = firstFrameId + frame;
    final start = frame * PcmFormat.bytesPerFrame;
    bytes[start] = id & 0xff;
    bytes[start + 1] = (id >> 8) & 0xff;
    for (var i = 2; i < PcmFormat.bytesPerFrame; i++) {
      bytes[start + i] = (id + i) & 0xff;
    }
  }
  return bytes;
}

void main() {
  group('PcmFormat', () {
    test('describes the 48 kHz mono PCM16 20 ms listen format', () {
      expect(PcmFormat.sampleRate, 48000);
      expect(PcmFormat.channelCount, 1);
      expect(PcmFormat.bytesPerSample, 2);
      expect(PcmFormat.samplesPerFrame, 960);
      expect(PcmFormat.bytesPerFrame, 1920);
      expect(PcmFormat.bytesPerSecond, 96000);
      expect(PcmFormat.bytesPerMillisecond, 96);
      expect(
        PcmFormat.durationForBytes(PcmFormat.bytesPerFrame),
        const Duration(milliseconds: 20),
      );
    });

    test('exposes the 160 / 650 / 180 ms buffer thresholds in bytes', () {
      expect(PcmFormat.prebufferBytes, 15360);
      expect(PcmFormat.maxBufferBytes, 62400);
      expect(PcmFormat.overflowRetainBytes, 17280);
      expect(PcmFormat.millisForBytes(PcmFormat.prebufferBytes), 160);
      expect(PcmFormat.millisForBytes(PcmFormat.maxBufferBytes), 650);
      expect(PcmFormat.millisForBytes(PcmFormat.overflowRetainBytes), 180);
    });
  });

  group('PcmRingBuffer', () {
    test('is empty initially and taking a frame consumes nothing', () {
      final buffer = PcmRingBuffer();
      expect(buffer.lengthBytes, 0);
      expect(buffer.isEmpty, isTrue);
      expect(buffer.hasFrame, isFalse);
      expect(buffer.availableFrames, 0);
      expect(buffer.isPrebuffered, isFalse);
      expect(buffer.bufferedMillis, 0);
      expect(buffer.bufferedDuration, Duration.zero);
      expect(buffer.takeFrame(), isNull);
      expect(buffer.takeFrames(1), isNull);
      expect(buffer.lengthBytes, 0);
    });

    test('renders complete 20 ms frames in order', () {
      final buffer = PcmRingBuffer();
      final data = frames(10, 3);
      buffer.append(data);
      expect(buffer.lengthBytes, 5760);
      expect(buffer.availableFrames, 3);
      expect(buffer.bufferedMillis, 60);
      expect(buffer.takeFrame(), data.sublist(0, 1920));
      expect(buffer.takeFrame(), data.sublist(1920, 3840));
      expect(buffer.takeFrame(), data.sublist(3840));
      expect(buffer.takeFrame(), isNull);
      expect(buffer.isEmpty, isTrue);
    });

    test('re-frames a frame split across arbitrary byte chunks', () {
      final buffer = PcmRingBuffer();
      final data = frames(3, 2);
      buffer.append(data.sublist(0, 1));
      buffer.append(data.sublist(1, 101));
      buffer.append(data.sublist(101, 820));
      expect(buffer.lengthBytes, 820);
      expect(buffer.takeFrame(), isNull);
      expect(buffer.lengthBytes, 820, reason: 'null must not consume data');
      buffer.append(data.sublist(820, 1920));
      expect(buffer.takeFrame(), data.sublist(0, 1920));
      expect(buffer.lengthBytes, 0);
      expect(buffer.takeFrame(), isNull);
      buffer.append(data.sublist(1920));
      expect(buffer.takeFrame(), data.sublist(1920));
      expect(buffer.isEmpty, isTrue);
    });

    test(
      'keeps a dangling odd byte and completes the sample with the next chunk',
      () {
        final buffer = PcmRingBuffer();
        final data = frames(7, 2);
        buffer.append(
          data.sublist(0, 1921),
        ); // one frame plus one dangling byte
        expect(buffer.takeFrame(), data.sublist(0, 1920));
        expect(buffer.lengthBytes, 1);
        expect(buffer.hasFrame, isFalse);
        buffer.append(data.sublist(1921));
        expect(buffer.lengthBytes, 1920);
        expect(buffer.takeFrame(), data.sublist(1920));
        expect(buffer.lengthBytes, 0);
      },
    );

    test('one chunk may carry several frames and returns sublists of it', () {
      final buffer = PcmRingBuffer();
      final data = frames(0, 4);
      buffer.append(data);
      expect(buffer.availableFrames, 4);
      expect(buffer.takeFrames(2), data.sublist(0, 3840));
      expect(buffer.availableFrames, 2);
      expect(buffer.takeFrames(10), data.sublist(3840));
      expect(buffer.takeFrames(1), isNull);
      expect(buffer.takeFrames(0), isNull);
    });

    test('reports the 160 ms prebuffer only once eight frames are queued', () {
      final buffer = PcmRingBuffer();
      buffer.append(frames(0, 7));
      expect(buffer.lengthBytes, 13440);
      expect(buffer.bufferedMillis, 140);
      expect(buffer.isPrebuffered, isFalse);
      buffer.append(frames(7, 1));
      expect(buffer.lengthBytes, 15360);
      expect(buffer.bufferedMillis, 160);
      expect(buffer.bufferedDuration, const Duration(milliseconds: 160));
      expect(buffer.bufferedSamples, 7680);
      expect(buffer.isPrebuffered, isTrue);
    });

    test('trims from the oldest audio to 180 ms after exceeding 650 ms', () {
      final buffer = PcmRingBuffer();
      final data = frames(0, 33);
      buffer.append(data.sublist(0, 32 * PcmFormat.bytesPerFrame));
      expect(buffer.lengthBytes, 61440);
      expect(buffer.bufferedMillis, 640);
      expect(buffer.lengthBytes, lessThanOrEqualTo(PcmFormat.maxBufferBytes));

      buffer.append(data.sublist(32 * PcmFormat.bytesPerFrame));
      expect(buffer.lengthBytes, PcmFormat.overflowRetainBytes);
      expect(buffer.bufferedMillis, 180);
      expect(buffer.availableFrames, 9);
      // The newest nine frames (24..32) survived, the oldest were dropped.
      expect(buffer.takeFrame(), data.sublist(24 * 1920, 25 * 1920));
      expect(buffer.availableFrames, 8);
    });

    test('trims on the exact byte boundary, not early', () {
      final buffer = PcmRingBuffer();
      final exact = Uint8List(PcmFormat.maxBufferBytes);
      for (var i = 0; i < exact.length; i++) {
        exact[i] = i & 0xff;
      }
      buffer.append(exact);
      expect(buffer.lengthBytes, PcmFormat.maxBufferBytes);
      expect(buffer.bufferedMillis, 650);
      expect(buffer.isPrebuffered, isTrue);

      buffer.append(Uint8List(96)); // 1 ms more pushes it over the limit
      expect(buffer.lengthBytes, PcmFormat.overflowRetainBytes);
      expect(buffer.bufferedMillis, 180);
    });

    test(
      'a single chunk larger than the buffer keeps its newest 180 ms tail',
      () {
        final buffer = PcmRingBuffer();
        final data = frames(0, 40);
        buffer.append(data);
        expect(buffer.lengthBytes, PcmFormat.overflowRetainBytes);
        expect(buffer.availableFrames, 9);
        expect(buffer.takeFrame(), data.sublist(31 * 1920, 32 * 1920));
      },
    );

    test(
      'can accumulate again after a trim and trims again on the next overflow',
      () {
        final buffer = PcmRingBuffer();
        buffer.append(frames(0, 33)); // -> 180 ms
        expect(buffer.bufferedMillis, 180);
        buffer.append(frames(100, 18)); // 180 + 360 = 540 ms
        expect(buffer.bufferedMillis, 540);
        buffer.append(frames(200, 6)); // 660 ms -> back to 180 ms
        expect(buffer.bufferedMillis, 180);
        final tail = Uint8List.fromList([...frames(115, 3), ...frames(200, 6)]);
        expect(
          buffer.takeFrame(),
          tail.sublist(0, 1920),
          reason: 'the tail of the newest chunk should survive',
        );
      },
    );

    test('reset drops everything and the buffer can be reused', () {
      final buffer = PcmRingBuffer();
      buffer.append(frames(0, 10));
      expect(buffer.lengthBytes, greaterThan(0));
      buffer.reset();
      expect(buffer.lengthBytes, 0);
      expect(buffer.bufferedMillis, 0);
      expect(buffer.takeFrame(), isNull);
      final next = frames(50, 1);
      buffer.append(next);
      expect(buffer.takeFrame(), next);
    });

    test('custom thresholds are honoured', () {
      final buffer = PcmRingBuffer(
        capacityBytes: 3840,
        overflowRetainBytes: 1920,
      );
      buffer.append(frames(0, 2));
      expect(buffer.lengthBytes, 3840);
      buffer.append(frames(2, 1));
      expect(buffer.lengthBytes, 1920);
      expect(buffer.takeFrame(), frames(2, 1));
    });

    test('empty and repeated appends are safe', () {
      final buffer = PcmRingBuffer();
      buffer.append(const <int>[]);
      buffer.append([]);
      expect(buffer.lengthBytes, 0);
      buffer.append(frames(0, 1));
      buffer.append(const <int>[]);
      expect(buffer.availableFrames, 1);
      expect(buffer.takeFrame(), frames(0, 1));
    });
  });
}
