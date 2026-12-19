import 'dart:math' as math;
import 'dart:typed_data';

/// Wire format constants for the media-worker listen stream.
///
/// The listen WebSocket sends 48 kHz, mono, signed 16-bit little-endian PCM in
/// 20 ms frames: 960 samples, 1920 bytes. The client never transcodes.
abstract final class PcmFormat {
  static const int sampleRate = 48000;
  static const int channelCount = 1;
  static const int bytesPerSample = 2;

  /// Duration of one listen WebSocket audio frame.
  static const int frameMillis = 20;

  /// Samples in one 20 ms frame (48 000 * 20 / 1000).
  static const int samplesPerFrame = sampleRate * frameMillis ~/ 1000;

  /// Bytes in one 20 ms frame: 960 samples * 2 bytes * 1 channel.
  static const int bytesPerFrame =
      samplesPerFrame * channelCount * bytesPerSample;

  /// Bytes per second of PCM16 mono at 48 kHz: 96 000.
  static const int bytesPerSecond = sampleRate * channelCount * bytesPerSample;

  /// Bytes per millisecond: 96.
  static const int bytesPerMillisecond = bytesPerSecond ~/ 1000;

  /// Playback starts once this much audio is buffered (160 ms).
  static const int prebufferMillis = 160;
  static const int prebufferBytes = prebufferMillis * bytesPerMillisecond;

  /// Upper bound of the listen ring buffer (650 ms).
  static const int maxBufferMillis = 650;
  static const int maxBufferBytes = maxBufferMillis * bytesPerMillisecond;

  /// When [maxBufferBytes] is exceeded the oldest audio is discarded until
  /// this much remains (180 ms), keeping latency close to live.
  static const int overflowRetainMillis = 180;
  static const int overflowRetainBytes =
      overflowRetainMillis * bytesPerMillisecond;

  /// Converts a PCM16 mono 48 kHz byte count to whole milliseconds.
  static int millisForBytes(int bytes) => bytes ~/ bytesPerMillisecond;

  /// Converts a PCM16 mono 48 kHz byte count to a [Duration].
  static Duration durationForBytes(int bytes) =>
      Duration(microseconds: bytes * 1000000 ~/ bytesPerSecond);
}

/// A bounded FIFO byte buffer that renders whole 20 ms PCM16 frames.
///
/// It accepts arbitrary chunk sizes from the listen WebSocket and re-frames the
/// byte stream: partial frames stay buffered until the remaining bytes arrive.
/// Reading is explicit and pull-based via [takeFrame]/[takeFrames]; a caller
/// that has no complete frame gets `null` and must not advance anything.
///
/// Overflow policy: once more than [capacityBytes] (default 650 ms) is queued,
/// the oldest bytes are dropped until [overflowRetainBytes] (default 180 ms)
/// remains. This bounds latency for a live stream that the platform sink could
/// not consume fast enough.
class PcmRingBuffer {
  PcmRingBuffer({
    this.capacityBytes = PcmFormat.maxBufferBytes,
    this.overflowRetainBytes = PcmFormat.overflowRetainBytes,
  }) : assert(capacityBytes > 0, 'capacityBytes must be positive'),
       assert(
         overflowRetainBytes >= 0 && overflowRetainBytes < capacityBytes,
         'overflowRetainBytes must be in [0, capacityBytes)',
       );

  /// Threshold above which the oldest queued audio is discarded.
  final int capacityBytes;

  /// Amount of audio kept after an overflow trim.
  final int overflowRetainBytes;

  Uint8List _storage = Uint8List(0);
  int _start = 0;
  int _length = 0;

  /// Number of valid bytes currently buffered.
  int get lengthBytes => _length;

  /// Whether no bytes are buffered.
  bool get isEmpty => _length == 0;

  /// Number of complete 20 ms frames that can be rendered right now.
  int get availableFrames => _length ~/ PcmFormat.bytesPerFrame;

  /// Whether at least one complete 20 ms frame is buffered.
  bool get hasFrame => _length >= PcmFormat.bytesPerFrame;

  /// Whether the 160 ms startup prebuffer has been reached.
  bool get isPrebuffered => _length >= PcmFormat.prebufferBytes;

  /// Buffered audio duration in whole milliseconds.
  int get bufferedMillis => PcmFormat.millisForBytes(_length);

  /// Buffered audio duration.
  Duration get bufferedDuration => PcmFormat.durationForBytes(_length);

  /// Buffered complete Mono PCM16 samples (may include a partial frame).
  int get bufferedSamples =>
      _length ~/ (PcmFormat.channelCount * PcmFormat.bytesPerSample);

  /// Appends [bytes] to the tail of the queue.
  ///
  /// Any chunk size is accepted. When the queue grows past [capacityBytes] the
  /// oldest audio is dropped (see the class documentation). The buffer never
  /// grows without bound, even if a single chunk is larger than its capacity.
  void append(List<int> bytes) {
    if (bytes.isEmpty) return;
    final incoming = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    if (incoming.length > capacityBytes) {
      // This chunk alone exceeds the whole buffer. Appending it and applying
      // the overflow policy leaves only its newest tail; do that directly so
      // an oversized peer message cannot force a huge allocation.
      reset();
      if (overflowRetainBytes == 0) return;
      final tailStart = incoming.length - overflowRetainBytes;
      _appendNewestTail(incoming, tailStart, overflowRetainBytes);
      return;
    }
    _ensureAppendable(incoming.length);
    _storage.setRange(
      _start + _length,
      _start + _length + incoming.length,
      incoming,
    );
    _length += incoming.length;
    if (_length > capacityBytes) {
      _dropOldest(_length - overflowRetainBytes);
    }
  }

  void _appendNewestTail(Uint8List source, int offset, int count) {
    _storage = Uint8List(count);
    _storage.setRange(0, count, source, offset);
    _start = 0;
    _length = count;
  }

  void _ensureAppendable(int addBytes) {
    final needed = _length + addBytes;
    if (_start + needed <= _storage.length) return;
    if (needed <= _storage.length) {
      // Compact: move the valid range back to index 0.
      _storage.setRange(0, _length, _storage, _start);
      _start = 0;
      return;
    }
    // Grow to the needed size (bounded by capacity + one incoming chunk).
    final grown = Uint8List(math.max(needed, _storage.length * 2));
    grown.setRange(0, _length, _storage, _start);
    _storage = grown;
    _start = 0;
  }

  void _dropOldest(int count) {
    if (count >= _length) {
      _start = 0;
      _length = 0;
      return;
    }
    if (count <= 0) return;
    _start += count;
    _length -= count;
  }

  /// Pops one complete 20 ms frame (1920 bytes), or returns `null` when fewer
  /// than [PcmFormat.bytesPerFrame] bytes are buffered.
  ///
  /// The returned buffer is a copy owned by the caller. On `null` nothing is
  /// consumed, so the next call after more data arrives re-frames correctly.
  Uint8List? takeFrame() {
    if (_length < PcmFormat.bytesPerFrame) return null;
    final frame = _storage.sublist(_start, _start + PcmFormat.bytesPerFrame);
    _dropOldest(PcmFormat.bytesPerFrame);
    if (_length == 0) _start = 0;
    return frame;
  }

  /// Pops up to [frameCount] complete frames as one contiguous byte buffer.
  ///
  /// Returns `null` if no complete frame is available. The returned buffer is
  /// always a multiple of [PcmFormat.bytesPerFrame].
  Uint8List? takeFrames(int frameCount) {
    if (frameCount <= 0) return null;
    final take = math.min(frameCount, availableFrames);
    if (take == 0) return null;
    final byteCount = take * PcmFormat.bytesPerFrame;
    final frames = _storage.sublist(_start, _start + byteCount);
    _dropOldest(byteCount);
    if (_length == 0) _start = 0;
    return frames;
  }

  /// Discards every buffered byte. The buffer can be reused immediately.
  void reset() {
    _storage = Uint8List(0);
    _start = 0;
    _length = 0;
  }
}
