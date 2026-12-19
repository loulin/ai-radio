import 'dart:typed_data';

import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';

/// Test seam over the `flutter_pcm_sound` plugin.
///
/// `PcmPlaybackEngine` only needs these five operations; tests can record
/// calls and trigger [setFeedCallback]'s callback without a platform channel.
abstract interface class PcmSoundSink {
  Future<void> setup({required int sampleRate, required int channelCount});

  Future<void> setFeedThreshold(int frames);

  void setFeedCallback(void Function(int remainingFrames)? callback);

  /// Queues 16-bit little-endian PCM samples owned by the caller.
  Future<void> feed(Uint8List pcm16le);

  Future<void> release();
}

/// Production adapter for `flutter_pcm_sound` 3.3.3.
///
/// Confirmed against the plugin source:
/// * `setup(sampleRate:, channelCount:)` creates the platform sink; on iOS it
///   selects the playback audio session category and activates it.
/// * The feed callback is invoked once per `feed()` when the native queue
///   falls to the configured threshold or drains to zero, with the number of
///   frames still queued. `start()` is only a convenience that invokes the
///   callback once; the engine primes playback with `feed()` directly.
/// * `release()` stops the native sink and clears its queue. Reusing the
///   plugin afterwards requires `setup()` again.
class FlutterPcmSoundSink implements PcmSoundSink {
  const FlutterPcmSoundSink({this.iosAllowBackgroundAudio = true});

  /// Passed to the iOS plugin; background playback additionally requires the
  /// host app to declare `UIBackgroundModes: audio` in Info.plist.
  final bool iosAllowBackgroundAudio;

  @override
  Future<void> setup({
    required int sampleRate,
    required int channelCount,
  }) async {
    // The default plugin log level prints every 20 ms feed call.
    await FlutterPcmSound.setLogLevel(LogLevel.error);
    await FlutterPcmSound.setup(
      sampleRate: sampleRate,
      channelCount: channelCount,
      iosAudioCategory: IosAudioCategory.playback,
      iosAllowBackgroundAudio: iosAllowBackgroundAudio,
    );
  }

  @override
  Future<void> setFeedThreshold(int frames) =>
      FlutterPcmSound.setFeedThreshold(frames);

  @override
  void setFeedCallback(void Function(int remainingFrames)? callback) {
    FlutterPcmSound.setFeedCallback(callback);
  }

  @override
  Future<void> feed(Uint8List pcm16le) {
    // PcmArrayInt16.feed serializes `bytes.buffer.asUint8List()`, which ignores
    // the ByteData view's offset and length. Hand it a freshly owned buffer
    // whose backing store is exactly the frame payload.
    final owned = Uint8List.fromList(pcm16le);
    final data = ByteData.sublistView(owned);
    return FlutterPcmSound.feed(PcmArrayInt16(bytes: data));
  }

  @override
  Future<void> release() => FlutterPcmSound.release();
}
