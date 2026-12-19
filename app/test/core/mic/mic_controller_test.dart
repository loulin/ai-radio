import 'dart:async';
import 'dart:typed_data';

import 'package:ai_radio/src/app/app_config.dart';
import 'package:ai_radio/src/core/api/api.dart';
import 'package:ai_radio/src/core/mic/mic.dart';
import 'package:ai_radio/src/core/models/models.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final DateTime _t0 = DateTime.utc(2026, 12, 16, 12);

final AppConfig _testConfig = AppConfig(
  controlBaseUri: Uri.parse('http://127.0.0.1:3300'),
  mediaBaseUri: Uri.parse('http://127.0.0.1:3310'),
  roomSlug: 'main',
);

MicLeaseDto _lease(DateTime expiresAt, {String token = 'lease-token-1'}) {
  return MicLeaseDto(
    micLeaseToken: token,
    expiresAt: expiresAt,
    roomId: 'room-1',
  );
}

Uint8List _pcm16(List<int> samples) {
  final data = ByteData(samples.length * 2);
  for (var i = 0; i < samples.length; i++) {
    data.setInt16(i * 2, samples[i], Endian.little);
  }
  return data.buffer.asUint8List();
}

Future<void> _settle() async {
  for (var i = 0; i < 25; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _FakeMicCapture implements MicCapturePort {
  bool permissionResult = true;
  Object? permissionError;
  Object? startError;

  int permissionRequests = 0;
  int startCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;

  StreamController<List<int>>? _controller;

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    final error = permissionError;
    if (error != null) throw error;
    return permissionResult;
  }

  @override
  Stream<List<int>> startPcm16kMono() {
    startCalls++;
    final error = startError;
    if (error != null) throw error;
    final controller = StreamController<List<int>>();
    _controller = controller;
    return controller.stream;
  }

  void emit(List<int> chunk) => _controller!.add(chunk);
  void emitError(Object error) => _controller!.addError(error);
  Future<void> endStream() async {
    final controller = _controller;
    if (controller != null) await controller.close();
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    final controller = _controller;
    _controller = null;
    if (controller != null && !controller.isClosed) {
      unawaited(controller.close());
    }
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

class _FakeMicUplinkConnection implements MicUplinkConnection {
  final StreamController<Object?> _events =
      StreamController<Object?>.broadcast();
  final List<Uint8List> sent = <Uint8List>[];
  int closeCalls = 0;
  bool closed = false;
  int? _closeCode;
  String? _closeReason;
  bool _eventsClosed = false;

  @override
  Stream<Object?> get events => _events.stream;

  @override
  void send(Uint8List frame) {
    if (closed) throw StateError('uplink is closed');
    sent.add(Uint8List.fromList(frame));
  }

  @override
  Future<void> close() async {
    closeCalls++;
    closed = true;
    if (!_eventsClosed) {
      _eventsClosed = true;
      unawaited(_events.close());
    }
  }

  void serverClose(int code) {
    _closeCode = code;
    _closeReason = 'server close';
    if (!_eventsClosed) {
      _eventsClosed = true;
      unawaited(_events.close());
    }
  }

  void serverError(Object error) => _events.addError(error);

  @override
  int? get closeCode => _closeCode;

  @override
  String? get closeReason => _closeReason;
}

class _FakeUplinkHub {
  final List<Uri> uris = <Uri>[];
  final List<_FakeMicUplinkConnection> connections =
      <_FakeMicUplinkConnection>[];
  Object? connectError;
  Completer<MicUplinkConnection>? pendingConnection;

  Future<MicUplinkConnection> connect(Uri uri) async {
    uris.add(uri);
    final pending = pendingConnection;
    if (pending != null) return pending.future;
    final error = connectError;
    if (error != null) throw error;
    final connection = _FakeMicUplinkConnection();
    connections.add(connection);
    return connection;
  }
}

class _FakeRadioApi extends RadioApi {
  _FakeRadioApi()
    : super(
        controlBaseUri: Uri.parse('http://127.0.0.1:3300'),
        sessionId: 'test-session',
        roomSlug: 'main',
      );

  int acquireCalls = 0;
  int releaseCalls = 0;
  final List<MicLeaseDto> leases = <MicLeaseDto>[];
  Object? acquireError;
  Object? releaseError;
  Completer<MicLeaseDto>? pendingAcquire;

  @override
  Future<MicLeaseDto> acquireMic() async {
    acquireCalls++;
    final pending = pendingAcquire;
    if (pending != null) return pending.future;
    final error = acquireError;
    if (error != null) throw error;
    if (leases.isEmpty) throw StateError('no lease queued for this test');
    return leases.removeAt(0);
  }

  @override
  Future<OkResponse> releaseMic() async {
    releaseCalls++;
    final error = releaseError;
    if (error != null) throw error;
    return const OkResponse(ok: true);
  }
}

final NotifierProvider<_TestRoomContextNotifier, MicRoomContext>
_testRoomContextProvider =
    NotifierProvider<_TestRoomContextNotifier, MicRoomContext>(
      _TestRoomContextNotifier.new,
    );

class _TestRoomContextNotifier extends Notifier<MicRoomContext> {
  @override
  MicRoomContext build() => const MicRoomContext();

  void setContext(MicRoomContext value) => state = value;
}

class _Harness {
  final _FakeMicCapture capture = _FakeMicCapture();
  final _FakeRadioApi api = _FakeRadioApi();
  final _FakeUplinkHub hub = _FakeUplinkHub();
  DateTime now = _t0;
  late final ProviderContainer container;
  late final ProviderSubscription<MicState> subscription;

  _Harness() {
    container = ProviderContainer(
      overrides: [
        appConfigProvider.overrideWithValue(_testConfig),
        radioApiProvider.overrideWith((ref) async => api),
        micCaptureProvider.overrideWithValue(capture),
        micUplinkConnectorProvider.overrideWithValue(hub.connect),
        micNowProvider.overrideWithValue(() => now),
        micRoomContextProvider.overrideWith(
          (ref) => ref.watch(_testRoomContextProvider),
        ),
      ],
    );
    subscription = container.listen<MicState>(
      micControllerProvider,
      (previous, next) {},
      fireImmediately: true,
    );
  }

  MicController get controller =>
      container.read(micControllerProvider.notifier);
  MicState get state => container.read(micControllerProvider);

  void setContext(MicRoomContext value) {
    container.read(_testRoomContextProvider.notifier).setContext(value);
  }

  void dispose() {
    subscription.close();
    container.dispose();
  }
}

void main() {
  test('permission denied stops before acquiring a lease', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.capture.permissionResult = false;

    await h.controller.acquire();

    expect(h.state.status, MicStatus.permissionDenied);
    expect(h.state.errorCode, 'MIC_PERMISSION_DENIED');
    expect(h.state.errorMessage, MicMessages.permissionDenied);
    expect(h.capture.permissionRequests, 1);
    expect(h.api.acquireCalls, 0);
    expect(h.capture.startCalls, 0);
    expect(h.hub.uris, isEmpty);
  });

  test('permission check failure maps to error without a lease', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.capture.permissionError = StateError('platform denied');

    await h.controller.acquire();

    expect(h.state.status, MicStatus.error);
    expect(h.state.errorCode, 'MIC_PERMISSION_CHECK_FAILED');
    expect(h.state.errorMessage, MicMessages.permissionCheckFailed);
    expect(h.api.acquireCalls, 0);
  });

  test(
    'happy path acquires, connects with token and sends 640-byte frames',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final expires = h.now.add(const Duration(seconds: 90));
      h.api.leases.add(_lease(expires));

      await h.controller.acquire();

      expect(h.state.status, MicStatus.onMic);
      expect(h.state.expiresAt, expires.toUtc());
      expect(h.state.remaining, const Duration(seconds: 90));
      expect(h.state.errorCode, isNull);
      expect(h.api.acquireCalls, 1);
      expect(h.capture.permissionRequests, 1);
      expect(h.capture.startCalls, 1);
      expect(h.hub.uris, hasLength(1));
      final uri = h.hub.uris.single;
      expect(uri.scheme, 'ws');
      expect(uri.path, '/ws/media/rooms/main/mic');
      expect(uri.queryParameters['token'], 'lease-token-1');
      expect(h.hub.connections, hasLength(1));
      final connection = h.hub.connections.single;

      final first = _pcm16(List<int>.filled(320, 1000));
      h.capture.emit(first);
      await _settle();
      expect(connection.sent, hasLength(1));
      expect(connection.sent.single, hasLength(640));
      expect(
        connection.sent.single,
        orderedEquals(applyPcm16Gain(first, micDefaultGain)),
      );

      // 100 leftover bytes do not produce a short frame; the next chunk finishes it.
      h.capture.emit(Uint8List(100));
      await _settle();
      expect(connection.sent, hasLength(1));
      h.capture.emit(Uint8List(540));
      await _settle();
      expect(connection.sent, hasLength(2));
      expect(connection.sent.every((frame) => frame.length == 640), isTrue);

      await h.controller.end();

      expect(h.state.status, MicStatus.idle);
      expect(h.state.expiresAt, isNull);
      expect(h.state.remaining, Duration.zero);
      expect(h.api.releaseCalls, 1);
      expect(h.capture.stopCalls, greaterThanOrEqualTo(1));
      expect(connection.closeCalls, greaterThanOrEqualTo(1));

      // Ending an idle controller again is a no-op (no duplicate release).
      await h.controller.end();
      expect(h.api.releaseCalls, 1);
    },
  );

  test('duplicate acquire calls share one permission and one lease', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.api.leases.add(_lease(h.now.add(const Duration(seconds: 90))));

    final first = h.controller.acquire();
    final second = h.controller.acquire();
    await Future.wait([first, second]);

    expect(h.state.status, MicStatus.onMic);
    expect(h.capture.permissionRequests, 1);
    expect(h.api.acquireCalls, 1);
    expect(h.hub.connections, hasLength(1));

    // Calling again while on mic must not start a second session either.
    await h.controller.acquire();
    expect(h.api.acquireCalls, 1);
    expect(h.capture.startCalls, 1);
    await h.controller.end();
  });

  test(
    'MIC_OCCUPIED from acquire maps to occupied and starts no capture',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      h.api.acquireError = RadioApiException(status: 409, code: 'MIC_OCCUPIED');

      await h.controller.acquire();

      expect(h.state.status, MicStatus.occupied);
      expect(h.state.errorCode, 'MIC_OCCUPIED');
      expect(h.state.errorMessage, MicMessages.occupied);
      expect(h.capture.startCalls, 0);
      expect(h.hub.uris, isEmpty);
      expect(h.api.releaseCalls, 0);
    },
  );

  test(
    'an unknown acquire failure maps to error with the API message',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      h.api.acquireError = RadioApiException(status: 500);

      await h.controller.acquire();

      expect(h.state.status, MicStatus.error);
      expect(h.state.errorCode, 'MIC_ACQUIRE_FAILED');
      expect(h.state.errorMessage, MicMessages.unknownError);
      expect(h.capture.startCalls, 0);
      expect(h.api.releaseCalls, 0);
    },
  );

  test('uplink connect failure releases the lease and stops cleanup', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.api.leases.add(_lease(h.now.add(const Duration(seconds: 90))));
    h.hub.connectError = StateError('refused');

    await h.controller.acquire();

    expect(h.state.status, MicStatus.error);
    expect(h.state.errorCode, 'MIC_UPLINK_FAILED');
    expect(h.state.errorMessage, MicMessages.uplinkFailed);
    expect(h.api.releaseCalls, 1);
    expect(h.capture.startCalls, 0);
    expect(h.capture.stopCalls, greaterThanOrEqualTo(1));
    expect(h.hub.uris, hasLength(1));
  });

  test(
    'capture start failure closes the socket and releases the lease',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      h.api.leases.add(_lease(h.now.add(const Duration(seconds: 90))));
      h.capture.startError = StateError('microphone busy');

      await h.controller.acquire();

      expect(h.state.status, MicStatus.error);
      expect(h.state.errorCode, 'MIC_CAPTURE_FAILED');
      expect(h.state.errorMessage, MicMessages.captureFailed);
      expect(h.api.releaseCalls, 1);
      expect(h.hub.connections.single.closeCalls, greaterThanOrEqualTo(1));
      expect(h.capture.stopCalls, greaterThanOrEqualTo(1));
    },
  );

  test(
    'capture stream error ends the session and releases everything',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      h.api.leases.add(_lease(h.now.add(const Duration(seconds: 90))));
      await h.controller.acquire();

      h.capture.emitError(StateError('device lost'));
      await _settle();

      expect(h.state.status, MicStatus.error);
      expect(h.state.errorCode, 'MIC_CAPTURE_FAILED');
      expect(h.state.errorMessage, MicMessages.captureFailed);
      expect(h.api.releaseCalls, 1);
      expect(h.capture.stopCalls, greaterThanOrEqualTo(1));
      expect(h.hub.connections.single.closeCalls, greaterThanOrEqualTo(1));
      expect(h.state.expiresAt, isNull);
      expect(h.state.remaining, Duration.zero);
    },
  );

  test('capture stream ending unexpectedly maps to captureEnded', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.api.leases.add(_lease(h.now.add(const Duration(seconds: 90))));
    await h.controller.acquire();

    await h.capture.endStream();
    await _settle();

    expect(h.state.status, MicStatus.error);
    expect(h.state.errorCode, 'MIC_CAPTURE_ENDED');
    expect(h.state.errorMessage, MicMessages.captureEnded);
    expect(h.api.releaseCalls, 1);
  });

  test('socket close code 4403 maps to expired and still releases', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.api.leases.add(_lease(h.now.add(const Duration(seconds: 90))));
    await h.controller.acquire();

    h.hub.connections.single.serverClose(4403);
    await _settle();

    expect(h.state.status, MicStatus.expired);
    expect(h.state.errorCode, 'MIC_LEASE_EXPIRED');
    expect(h.state.errorMessage, MicMessages.expired);
    expect(h.api.releaseCalls, 1);
    expect(h.capture.stopCalls, greaterThanOrEqualTo(1));
  });

  test('an ordinary socket close maps to an error and releases', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.api.leases.add(_lease(h.now.add(const Duration(seconds: 90))));
    await h.controller.acquire();

    h.hub.connections.single.serverClose(1000);
    await _settle();

    expect(h.state.status, MicStatus.error);
    expect(h.state.errorCode, 'MIC_UPLINK_CLOSED');
    expect(h.state.errorMessage, MicMessages.uplinkClosed);
    expect(h.api.releaseCalls, 1);
  });

  test('socket error maps to an error and releases', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.api.leases.add(_lease(h.now.add(const Duration(seconds: 90))));
    await h.controller.acquire();

    h.hub.connections.single.serverError(StateError('network reset'));
    await _settle();

    expect(h.state.status, MicStatus.error);
    expect(h.state.errorCode, 'MIC_UPLINK_CLOSED');
    expect(h.api.releaseCalls, 1);
  });

  test(
    'gain clamps to 0..2 and is applied before the 640-byte frame',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      h.api.leases.add(_lease(h.now.add(const Duration(seconds: 90))));
      await h.controller.acquire();
      final connection = h.hub.connections.single;

      expect(h.state.gain, micDefaultGain);
      h.controller.setGain(3);
      expect(h.state.gain, 2.0);
      h.controller.setGain(-1);
      expect(h.state.gain, 0.0);
      h.controller.setGain(2);
      expect(h.state.gain, 2.0);
      expect(() => h.controller.setGain(double.nan), throwsArgumentError);

      final samples = List<int>.generate(320, (i) {
        if (i == 0) return 20000;
        if (i == 1) return -20000;
        return 100;
      });
      final frame = _pcm16(samples);
      h.capture.emit(frame);
      await _settle();
      expect(connection.sent, hasLength(1));
      expect(connection.sent.single, orderedEquals(applyPcm16Gain(frame, 2.0)));
      final data = ByteData.sublistView(connection.sent.single);
      expect(data.getInt16(0, Endian.little), 32767);
      expect(data.getInt16(2, Endian.little), -32768);
      expect(data.getInt16(4, Endian.little), 200);

      h.controller.setGain(0);
      h.capture.emit(_pcm16(List<int>.filled(320, 12000)));
      await _settle();
      expect(connection.sent, hasLength(2));
      expect(connection.sent[1], everyElement(0));

      await h.controller.end();
    },
  );

  test(
    'ending while the acquire lease request is in flight releases it',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final pending = Completer<MicLeaseDto>();
      h.api.pendingAcquire = pending;

      final acquireFuture = h.controller.acquire();
      await _settle();
      expect(h.api.acquireCalls, 1);
      expect(h.state.status, MicStatus.acquiring);

      final endFuture = h.controller.end();
      expect(h.state.status, MicStatus.ending);
      expect(h.api.releaseCalls, 0);

      pending.complete(_lease(h.now.add(const Duration(seconds: 90))));
      await endFuture;
      await acquireFuture;

      expect(h.state.status, MicStatus.idle);
      expect(h.api.releaseCalls, 1);
      expect(h.capture.startCalls, 0);
      expect(h.hub.uris, isEmpty);
      expect(h.state.expiresAt, isNull);
    },
  );

  test(
    'closing the last listener (page pop) stops capture and releases',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      h.api.leases.add(_lease(h.now.add(const Duration(seconds: 90))));
      await h.controller.acquire();
      expect(h.state.status, MicStatus.onMic);

      h.subscription.close();
      await _settle();

      expect(h.api.releaseCalls, 1);
      expect(h.capture.stopCalls, greaterThanOrEqualTo(1));
      expect(h.hub.connections.single.closeCalls, greaterThanOrEqualTo(1));
    },
  );

  test(
    'DJ phase and transcript are mirrored from the room context only',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      expect(h.state.djState, DjState.idle);
      expect(h.state.transcript, '');

      h.setContext(
        const MicRoomContext(
          djState: DjState.speaking,
          transcript: '夜色还长，你慢慢说。',
        ),
      );
      await _settle();
      expect(h.state.djState, DjState.speaking);
      expect(h.state.transcript, '夜色还长，你慢慢说。');

      h.setContext(const MicRoomContext(djState: DjState.listening));
      await _settle();
      expect(h.state.djState, DjState.listening);
      expect(h.state.transcript, '');
    },
  );

  test(
    'release errors are swallowed and local cleanup still reaches idle',
    () async {
      final h = _Harness();
      addTearDown(h.dispose);
      h.api.leases.add(_lease(h.now.add(const Duration(seconds: 90))));
      h.api.releaseError = StateError('network down');
      await h.controller.acquire();

      await h.controller.end();

      expect(h.state.status, MicStatus.idle);
      expect(h.api.releaseCalls, 1);
      expect(h.capture.stopCalls, greaterThanOrEqualTo(1));
      expect(h.hub.connections.single.closeCalls, greaterThanOrEqualTo(1));
    },
  );

  testWidgets('lease countdown follows expires_at and expiry cleans up', (
    WidgetTester tester,
  ) async {
    final h = _Harness();
    final expires = h.now.add(const Duration(seconds: 90));
    h.api.leases.add(_lease(expires));
    await h.controller.acquire();
    expect(h.state.status, MicStatus.onMic);
    expect(h.state.remaining, const Duration(seconds: 90));

    h.now = h.now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(h.state.remaining, const Duration(seconds: 89));

    h.now = expires;
    await tester.pump(const Duration(seconds: 90));
    await tester.pump();

    expect(h.state.status, MicStatus.expired);
    expect(h.state.errorCode, 'MIC_LEASE_EXPIRED');
    expect(h.state.errorMessage, MicMessages.expired);
    expect(h.state.expiresAt, isNull);
    expect(h.state.remaining, Duration.zero);
    expect(h.api.acquireCalls, 1);
    expect(h.api.releaseCalls, 1);
    expect(h.capture.stopCalls, greaterThanOrEqualTo(1));
    expect(h.hub.connections.single.closeCalls, greaterThanOrEqualTo(1));

    h.dispose();
  });

  testWidgets('background longer than the grace period ends the session', (
    WidgetTester tester,
  ) async {
    final h = _Harness();
    h.api.leases.add(_lease(h.now.add(const Duration(seconds: 90))));
    await h.controller.acquire();
    expect(h.state.status, MicStatus.onMic);

    h.controller.handleAppLifecycleState(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 4));
    expect(h.state.status, MicStatus.onMic);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(h.state.status, MicStatus.idle);
    expect(h.api.releaseCalls, 1);

    h.dispose();
  });

  testWidgets('resuming within the grace period cancels the background end', (
    WidgetTester tester,
  ) async {
    final h = _Harness();
    h.api.leases.add(_lease(h.now.add(const Duration(seconds: 90))));
    await h.controller.acquire();

    h.controller.handleAppLifecycleState(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 3));
    h.controller.handleAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 5));
    expect(h.state.status, MicStatus.onMic);
    expect(h.api.releaseCalls, 0);

    await h.controller.end();
    await tester.pump();
    h.dispose();
  });
}
