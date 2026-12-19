import 'dart:async';
import 'dart:typed_data';

import 'package:ai_radio/src/core/mic/mic_capture_port.dart';
import 'package:ai_radio/src/core/mic/record_mic_capture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';

class _FakeAudioRecorder implements AudioRecorder {
  bool hasPermissionResult = true;
  bool supportsEncoder = true;
  Object? permissionError;
  Object? startStreamError;
  Object? stopError;

  int permissionRequests = 0;
  bool lastRequestFlag = false;
  int startStreamCalls = 0;
  int stopCalls = 0;
  int cancelCalls = 0;
  int disposeCalls = 0;
  RecordConfig? lastConfig;
  StreamController<Uint8List>? _controller;

  @override
  Future<bool> hasPermission({bool request = true}) async {
    permissionRequests++;
    lastRequestFlag = request;
    final error = permissionError;
    if (error != null) throw error;
    return hasPermissionResult;
  }

  @override
  Future<bool> isEncoderSupported(AudioEncoder encoder) async =>
      supportsEncoder && encoder == AudioEncoder.pcm16bits;

  @override
  Future<Stream<Uint8List>> startStream(RecordConfig config) async {
    startStreamCalls++;
    lastConfig = config;
    final error = startStreamError;
    if (error != null) throw error;
    final controller = StreamController<Uint8List>();
    _controller = controller;
    return controller.stream;
  }

  void emit(List<int> bytes) => _controller!.add(Uint8List.fromList(bytes));

  @override
  Future<String?> stop() async {
    stopCalls++;
    final error = stopError;
    if (error != null) throw error;
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(controller.close());
    return null;
  }

  @override
  Future<void> cancel() async {
    cancelCalls++;
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(controller.close());
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('requestPermission asks the plugin and returns the answer', () async {
    final fake = _FakeAudioRecorder()..hasPermissionResult = false;
    final capture = RecordMicCapture(recorder: fake);
    expect(await capture.requestPermission(), isFalse);
    expect(fake.permissionRequests, 1);
    expect(fake.lastRequestFlag, isTrue);
    fake.hasPermissionResult = true;
    expect(await capture.requestPermission(), isTrue);
  });

  test(
    'requestPermission wraps platform errors as MicCaptureException',
    () async {
      final fake = _FakeAudioRecorder()..permissionError = StateError('denied');
      final capture = RecordMicCapture(recorder: fake);
      await expectLater(
        capture.requestPermission(),
        throwsA(isA<MicCaptureException>()),
      );
    },
  );

  test('captures with pcm16bits, 16000 Hz, mono and forwards bytes', () async {
    final fake = _FakeAudioRecorder();
    final capture = RecordMicCapture(recorder: fake);
    final received = <int>[];
    final errors = <Object>[];
    final done = Completer<void>();
    final stream = capture.startPcm16kMono();
    final subscription = stream.listen(
      received.addAll,
      onError: errors.add,
      onDone: done.complete,
    );
    await _settle();

    expect(fake.startStreamCalls, 1);
    final config = fake.lastConfig!;
    expect(config.encoder, AudioEncoder.pcm16bits);
    expect(config.sampleRate, 16000);
    expect(config.numChannels, 1);
    expect(config.echoCancel, isTrue);
    expect(config.noiseSuppress, isTrue);
    expect(config.autoGain, isFalse);

    fake.emit([1, 2, 3]);
    fake.emit([4, 5]);
    await _settle();
    expect(received, [1, 2, 3, 4, 5]);
    expect(errors, isEmpty);

    await capture.stop();
    expect(fake.stopCalls, 1);
    await done.future.timeout(const Duration(seconds: 1));
    expect(errors, isEmpty);
    await subscription.cancel();
  });

  test('stop is a no-op before a capture has started', () async {
    final fake = _FakeAudioRecorder();
    final capture = RecordMicCapture(recorder: fake);
    await capture.stop();
    expect(fake.stopCalls, 0);
    await capture.requestPermission();
    await capture.stop();
    expect(fake.stopCalls, 0);
  });

  test(
    'an unsupported pcm16 encoder fails the stream without starting',
    () async {
      final fake = _FakeAudioRecorder()..supportsEncoder = false;
      final capture = RecordMicCapture(recorder: fake);
      await expectLater(
        capture.startPcm16kMono().first,
        throwsA(isA<MicCaptureException>()),
      );
      expect(fake.startStreamCalls, 0);
    },
  );

  test('startStream errors are wrapped in MicCaptureException', () async {
    final fake = _FakeAudioRecorder()..startStreamError = StateError('boom');
    final capture = RecordMicCapture(recorder: fake);
    await expectLater(
      capture.startPcm16kMono().first,
      throwsA(isA<MicCaptureException>()),
    );
  });

  test('stop failure is wrapped and falls back to cancel', () async {
    final fake = _FakeAudioRecorder();
    final capture = RecordMicCapture(recorder: fake);
    final subscription = capture.startPcm16kMono().listen((_) {});
    await _settle();
    fake.stopError = StateError('device gone');
    await expectLater(capture.stop(), throwsA(isA<MicCaptureException>()));
    expect(fake.cancelCalls, 1);
    await subscription.cancel();
  });

  test('dispose releases the plugin recorder', () async {
    final fake = _FakeAudioRecorder();
    final capture = RecordMicCapture(recorder: fake);
    await capture.requestPermission();
    await capture.dispose();
    expect(fake.disposeCalls, 1);
  });
}
