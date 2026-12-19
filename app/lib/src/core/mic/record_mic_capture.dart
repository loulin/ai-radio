import 'dart:async';
import 'dart:typed_data';

import 'package:record/record.dart';

import 'mic_capture_port.dart';

/// [MicCapturePort] backed by the `record` 7.2.0 plugin.
///
/// The plugin is configured for raw PCM16 (`AudioEncoder.pcm16bits`),
/// 16 kHz, mono. `record` performs the platform resampling to the requested
/// rate and yields little-endian PCM bytes without a container header.
class RecordMicCapture implements MicCapturePort {
  RecordMicCapture({
    AudioRecorder? recorder,
    this.echoCancel = true,
    this.noiseSuppress = true,
    this.autoGain = false,
  }) : _injectedRecorder = recorder;

  static const int sampleRate = 16000;
  static const int numChannels = 1;

  final AudioRecorder? _injectedRecorder;
  final bool echoCancel;
  final bool noiseSuppress;
  final bool autoGain;

  AudioRecorder? _createdRecorder;
  bool _starting = false;
  bool _recording = false;
  int _generation = 0;

  AudioRecorder get _recorder {
    final injected = _injectedRecorder;
    if (injected != null) return injected;
    return _createdRecorder ??= AudioRecorder();
  }

  /// The exact configuration requested from `record`.
  RecordConfig get recordConfig => RecordConfig(
    encoder: AudioEncoder.pcm16bits,
    sampleRate: sampleRate,
    numChannels: numChannels,
    bitRate: sampleRate * numChannels * 16,
    echoCancel: echoCancel,
    noiseSuppress: noiseSuppress,
    autoGain: autoGain,
  );

  @override
  Future<bool> requestPermission() async {
    try {
      return await _recorder.hasPermission(request: true);
    } on MicCaptureException {
      rethrow;
    } catch (error) {
      throw MicCaptureException(
        'Unable to request microphone permission (${error.runtimeType})',
        cause: error,
      );
    }
  }

  @override
  Stream<List<int>> startPcm16kMono() {
    final generation = ++_generation;
    final recorder = _recorder;
    return _openStream(generation, recorder);
  }

  Stream<List<int>> _openStream(int generation, AudioRecorder recorder) async* {
    try {
      final supported = await recorder.isEncoderSupported(
        AudioEncoder.pcm16bits,
      );
      if (!supported) {
        throw const MicCaptureException(
          'PCM16 16 kHz capture is not supported on this device',
        );
      }
      if (generation != _generation) return;

      _starting = true;
      final Stream<Uint8List> stream;
      try {
        stream = await recorder.startStream(recordConfig);
      } finally {
        _starting = false;
      }
      if (generation != _generation) {
        await _safeStop(recorder);
        return;
      }
      _recording = true;
      try {
        yield* stream;
      } finally {
        if (generation == _generation) _recording = false;
      }
    } on MicCaptureException {
      rethrow;
    } catch (error) {
      throw MicCaptureException(
        'Unable to start microphone capture (${error.runtimeType})',
        cause: error,
      );
    }
  }

  @override
  Future<void> stop() async {
    final wasActive = _recording || _starting;
    _generation++;
    _starting = false;
    _recording = false;
    if (!wasActive) return;
    final injected = _injectedRecorder;
    final created = _createdRecorder;
    final recorder = injected ?? created;
    if (recorder == null) return;
    try {
      await recorder.stop();
    } catch (error) {
      try {
        await recorder.cancel();
      } catch (_) {
        // Cleanup below is best effort after a stop failure.
      }
      throw MicCaptureException(
        'Unable to stop microphone capture (${error.runtimeType})',
        cause: error,
      );
    }
  }

  Future<void> _safeStop(AudioRecorder recorder) async {
    try {
      await recorder.stop();
    } catch (_) {
      // The take may already have ended; nothing else to clean up here.
    }
  }

  @override
  Future<void> dispose() async {
    _generation++;
    _starting = false;
    _recording = false;
    final injected = _injectedRecorder;
    final created = _createdRecorder;
    final recorder = injected ?? created;
    if (recorder == null) return;
    try {
      await recorder.stop();
    } catch (_) {
      // A recorder that never started may reject stop; dispose still runs.
    }
    try {
      await recorder.dispose();
    } catch (_) {
      // Disposal is terminal; there is no recovery path to surface.
    }
    _createdRecorder = null;
  }
}
