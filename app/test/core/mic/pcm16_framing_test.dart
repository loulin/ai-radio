import 'dart:typed_data';

import 'package:ai_radio/src/core/mic/pcm16_framing.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _pcmBytes(List<int> samples) {
  final data = ByteData(samples.length * 2);
  for (var i = 0; i < samples.length; i++) {
    data.setInt16(i * 2, samples[i], Endian.little);
  }
  return data.buffer.asUint8List();
}

List<int> _samples(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  return [
    for (var i = 0; i < bytes.length; i += 2) data.getInt16(i, Endian.little),
  ];
}

List<int> _flatten(List<Uint8List> frames) => [
  for (final frame in frames) ...frame,
];

void main() {
  group('uplink format constants', () {
    test('describe 20 ms of 16 kHz mono PCM16', () {
      expect(micSampleRateHz, 16000);
      expect(micChannelCount, 1);
      expect(micFrameDurationMs, 20);
      expect(micSamplesPerFrame, 320);
      expect(micFrameBytes, 640);
      expect(micDefaultGain, 0.8);
    });
  });

  group('applyPcm16Gain', () {
    test('gain 0 mutes every sample', () {
      final input = _pcmBytes([1000, -2000, 32767, -32768]);
      final out = applyPcm16Gain(input, 0);
      expect(out, everyElement(0));
      expect(out.length, input.length);
    });

    test('gain 1 is an identity copy and does not alias the input', () {
      final input = _pcmBytes([1000, -2000, 32767, -32768]);
      final out = applyPcm16Gain(input, 1);
      expect(out, input);
      expect(identical(out, input), isFalse);
      out[0] = 0;
      expect(input[0], isNot(0));
    });

    test('gain 0.5 scales positive and negative samples', () {
      final out = applyPcm16Gain(_pcmBytes([1000, -1000, 3, -3]), 0.5);
      expect(_samples(out), [500, -500, 2, -2]);
    });

    test('gain 2 clips to the int16 range instead of wrapping', () {
      final out = applyPcm16Gain(
        _pcmBytes([20000, -20000, 32767, -32768, 0, 100]),
        2,
      );
      expect(_samples(out), [32767, -32768, 32767, -32768, 0, 200]);
    });

    test('gain is clamped to 0..2', () {
      expect(() => applyPcm16Gain(_pcmBytes([1]), -0.01), throwsArgumentError);
      expect(() => applyPcm16Gain(_pcmBytes([1]), 2.01), throwsArgumentError);
      expect(
        () => applyPcm16Gain(_pcmBytes([1]), double.nan),
        throwsArgumentError,
      );
      expect(
        () => applyPcm16Gain(_pcmBytes([1]), double.infinity),
        throwsArgumentError,
      );
    });

    test('leaves the input buffer untouched and keeps odd trailing byte', () {
      final input = Uint8List.fromList([0x34, 0x12, 0x7f]);
      final before = List<int>.of(input);
      final out = applyPcm16Gain(input, 2);
      expect(_samples(out.sublist(0, 2)), [0x1234 * 2]);
      expect(out[2], 0x7f);
      expect(input, before);
    });
  });

  group('Pcm16FrameChunker', () {
    test('emits complete 640 byte frames and keeps the remainder', () {
      final chunker = Pcm16FrameChunker();
      final input = List<int>.generate(1279, (i) => i % 251);
      final first = chunker.add(input);
      expect(first, hasLength(1));
      expect(first.single, hasLength(micFrameBytes));
      expect(first.single, input.sublist(0, micFrameBytes));
      expect(chunker.bufferedBytes, 639);

      final second = chunker.add([77]);
      expect(second, hasLength(1));
      expect(second.single.sublist(0, 639), input.sublist(micFrameBytes));
      expect(second.single.last, 77);
      expect(chunker.bufferedBytes, 0);
    });

    test('an arbitrary large chunk yields multiple frames plus remainder', () {
      final chunker = Pcm16FrameChunker();
      final input = List<int>.generate(1500, (i) => i % 253);
      final frames = chunker.add(input);
      expect(frames, hasLength(2));
      expect(frames.every((frame) => frame.length == micFrameBytes), isTrue);
      expect(_flatten(frames), input.sublist(0, 1280));
      expect(chunker.bufferedBytes, 220);
    });

    test('exact multiple leaves no remainder and empty adds are ignored', () {
      final chunker = Pcm16FrameChunker();
      expect(chunker.add(const []), isEmpty);
      expect(chunker.bufferedBytes, 0);
      final frames = chunker.add(List<int>.generate(1280, (i) => i % 251));
      expect(frames, hasLength(2));
      expect(chunker.bufferedBytes, 0);
      expect(chunker.flush(), isNull);
    });

    test('short chunks stay buffered until the frame is complete', () {
      final chunker = Pcm16FrameChunker();
      expect(chunker.add(List<int>.filled(639, 1)), isEmpty);
      expect(chunker.bufferedBytes, 639);
      final frame = chunker.add([2]).single;
      expect(frame.length, 640);
      expect(frame.last, 2);
    });

    test('flush pads a partial frame with silence and clears buffer', () {
      final chunker = Pcm16FrameChunker();
      chunker.add([1, 2, 3]);
      final tail = chunker.flush();
      expect(tail, isNotNull);
      expect(tail!.length, micFrameBytes);
      expect(tail.sublist(0, 3), [1, 2, 3]);
      expect(tail.sublist(3), everyElement(0));
      expect(chunker.bufferedBytes, 0);
      expect(chunker.flush(), isNull);

      chunker.add([4, 5]);
      chunker.reset();
      expect(chunker.bufferedBytes, 0);
    });

    test('custom even frame size is honored', () {
      final chunker = Pcm16FrameChunker(frameBytes: 8);
      final frames = chunker.add(List<int>.generate(20, (i) => i));
      expect(frames, hasLength(2));
      expect(frames.every((frame) => frame.length == 8), isTrue);
      expect(chunker.bufferedBytes, 4);
    });
  });

  group('Pcm16UplinkEncoder', () {
    test('odd chunk boundaries never misalign samples or change gain', () {
      final input = _pcmBytes([
        for (var i = 0; i < 400; i++) (i.isEven ? 1 : -1) * (i * 37 % 20000),
      ]);
      const gain = 0.75;
      final expected = applyPcm16Gain(input, gain);
      final encoder = Pcm16UplinkEncoder(gain: gain);
      final output = <int>[];
      var offset = 0;
      for (final size in [1, 333, 2, 640, 24, 7, 500, 1000]) {
        if (offset >= input.length) break;
        final end = (offset + size).clamp(0, input.length);
        final frames = encoder.add(input.sublist(offset, end));
        for (final frame in frames) {
          expect(frame.length, micFrameBytes);
        }
        output.addAll(_flatten(frames));
        offset = end;
      }
      if (offset < input.length) {
        output.addAll(_flatten(encoder.add(input.sublist(offset))));
      }
      final tail = encoder.flush();
      if (tail != null) output.addAll(tail);
      expect(output.sublist(0, expected.length), expected);
      expect(output.length % micFrameBytes, 0);
      expect(encoder.bufferedBytes, 0);
    });

    test('gain changes apply to following samples and reset clears audio', () {
      final encoder = Pcm16UplinkEncoder(gain: 0.8);
      encoder.add(List<int>.filled(micFrameBytes, 1));
      expect(encoder.bufferedBytes, 0);
      encoder.add([1, 2, 3]);
      expect(encoder.bufferedBytes, 3);
      encoder.reset();
      expect(encoder.bufferedBytes, 0);

      encoder.gain = 2;
      final frames = encoder.add(_pcmBytes([10000]));
      expect(frames, isEmpty);
      final tail = encoder.flush();
      expect(_samples(tail!).first, 20000);
      expect(() => encoder.gain = 2.1, throwsArgumentError);
    });
  });
}
