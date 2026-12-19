import 'dart:typed_data';

/// Audio format constants for the AI Radio microphone uplink.
///
/// The media worker expects 16 kHz mono signed PCM16 little-endian frames of
/// 20 ms (320 samples / 640 bytes).
const int micSampleRateHz = 16000;
const int micChannelCount = 1;
const int micFrameDurationMs = 20;
const int micSamplesPerFrame = micSampleRateHz * micFrameDurationMs ~/ 1000;
const int micFrameBytes = micSamplesPerFrame * 2;
const double micMinGain = 0.0;
const double micMaxGain = 2.0;
const double micDefaultGain = 0.8;

void _checkGain(double gain) {
  if (!gain.isFinite || gain < micMinGain || gain > micMaxGain) {
    throw ArgumentError.value(
      gain,
      'gain',
      'must be finite and between $micMinGain and $micMaxGain',
    );
  }
}

/// Applies a linear input gain to signed 16-bit little-endian PCM.
///
/// [gain] is a multiplier in the range 0.0 (mute) to 2.0 (200%). Every
/// sample is rounded to the nearest integer and clipped to the signed int16
/// range, so loud input never wraps around. The input is not mutated and a
/// new buffer of the same length is returned. When the byte length is odd,
/// the final dangling byte is copied unchanged (it is not a complete sample).
Uint8List applyPcm16Gain(List<int> pcm, double gain) {
  _checkGain(gain);
  final out = Uint8List(pcm.length);
  if (gain == 1.0) {
    out.setAll(0, pcm);
    return out;
  }
  final sampleCount = pcm.length ~/ 2;
  for (var sample = 0; sample < sampleCount; sample++) {
    final offset = sample * 2;
    var value = (pcm[offset] & 0xff) | ((pcm[offset + 1] & 0xff) << 8);
    if (value >= 0x8000) value -= 0x10000;
    var scaled = gain == 0.0 ? 0 : (value * gain).round();
    if (scaled > 32767) scaled = 32767;
    if (scaled < -32768) scaled = -32768;
    out[offset] = scaled & 0xff;
    out[offset + 1] = (scaled >> 8) & 0xff;
  }
  if (pcm.length.isOdd) out[pcm.length - 1] = pcm.last & 0xff;
  return out;
}

/// Splits an arbitrary PCM byte stream into fixed-size uplink frames.
///
/// Only complete [frameBytes] frames are returned. Any trailing bytes are
/// kept in an internal buffer and become the prefix of the next frame, so
/// chunk boundaries from the platform recorder never leak into the stream.
class Pcm16FrameChunker {
  Pcm16FrameChunker({this.frameBytes = micFrameBytes})
    : assert(frameBytes > 0),
      assert(frameBytes.isEven, 'PCM16 frames must contain whole samples');

  final int frameBytes;
  final BytesBuilder _pending = BytesBuilder();

  /// Bytes currently buffered while waiting for the next complete frame.
  int get bufferedBytes => _pending.length;

  /// Adds [bytes] and returns every complete frame that became available.
  List<Uint8List> add(List<int> bytes) {
    if (bytes.isEmpty) return const <Uint8List>[];
    _pending.add(bytes);
    if (_pending.length < frameBytes) return const <Uint8List>[];
    final buffered = _pending.takeBytes();
    final frameCount = buffered.length ~/ frameBytes;
    final frames = <Uint8List>[
      for (var i = 0; i < frameCount; i++)
        Uint8List.sublistView(buffered, i * frameBytes, (i + 1) * frameBytes),
    ];
    final consumed = frameCount * frameBytes;
    if (consumed < buffered.length) {
      _pending.add(Uint8List.sublistView(buffered, consumed));
    }
    return frames;
  }

  /// Flushes the buffered remainder as one last frame.
  ///
  /// With [padWithSilence] the frame is zero-padded to a complete
  /// [frameBytes] frame, which is what the media worker expects. Returns
  /// `null` when nothing is buffered. The chunker is empty afterwards.
  Uint8List? flush({bool padWithSilence = true}) {
    if (_pending.isEmpty) return null;
    final remainder = _pending.takeBytes();
    if (!padWithSilence || remainder.length == frameBytes) return remainder;
    final padded = Uint8List(frameBytes)..setAll(0, remainder);
    return padded;
  }

  /// Drops any buffered remainder (used when a capture session ends).
  void reset() => _pending.clear();
}

/// Stateful encoder for the microphone uplink.
///
/// Applies the current gain and then frames the stream into 640-byte
/// PCM16 frames. It keeps one dangling byte across chunk boundaries so an
/// odd-sized platform chunk can never misalign the int16 samples.
class Pcm16UplinkEncoder {
  Pcm16UplinkEncoder({double gain = micDefaultGain}) : _gain = _validated(gain);

  final Pcm16FrameChunker _chunker = Pcm16FrameChunker();
  double _gain;
  int? _carryByte;

  double get gain => _gain;

  /// Sets the input gain multiplier (0.0 to 2.0).
  set gain(double value) => _gain = _validated(value);

  /// Bytes waiting to be sent, including a possible dangling odd byte.
  int get bufferedBytes =>
      _chunker.bufferedBytes + (_carryByte == null ? 0 : 1);

  static double _validated(double gain) {
    _checkGain(gain);
    return gain;
  }

  /// Consumes [bytes], returning zero or more complete uplink frames.
  List<Uint8List> add(List<int> bytes) {
    if (bytes.isEmpty) return const <Uint8List>[];
    final frames = <Uint8List>[];
    var start = 0;
    final carry = _carryByte;
    _carryByte = null;
    if (carry != null) {
      final pair = Uint8List(2)..[0] = carry;
      pair[1] = bytes[0];
      frames.addAll(_chunker.add(applyPcm16Gain(pair, _gain)));
      start = 1;
    }
    final evenEnd = start + ((bytes.length - start) & ~1);
    if (evenEnd > start) {
      final chunk = bytes is Uint8List
          ? Uint8List.sublistView(bytes, start, evenEnd)
          : Uint8List.fromList(bytes.sublist(start, evenEnd));
      frames.addAll(_chunker.add(applyPcm16Gain(chunk, _gain)));
    }
    if (evenEnd < bytes.length) _carryByte = bytes.last & 0xff;
    return frames;
  }

  /// Flushes any remainder as a zero-padded final uplink frame.
  Uint8List? flush() {
    final carry = _carryByte;
    _carryByte = null;
    if (carry != null) {
      final pair = Uint8List(2)..[0] = carry;
      _chunker.add(applyPcm16Gain(pair, _gain));
    }
    return _chunker.flush();
  }

  /// Clears buffered audio, e.g. after the capture session ends.
  void reset() {
    _carryByte = null;
    _chunker.reset();
  }
}
