import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_config.dart';
import '../api/api.dart';
import '../models/models.dart';
import '../room/room_controller.dart';
import 'mic_capture_port.dart';
import 'mic_state.dart';
import 'mic_uplink.dart';
import 'pcm16_framing.dart';
import 'record_mic_capture.dart';

/// How long the controller waits for the microphone WebSocket handshake.
const Duration micUplinkConnectTimeout = Duration(seconds: 10);

/// v1 releases a live microphone session if the app stays in the background.
const Duration micBackgroundGrace = Duration(seconds: 5);

/// Capture port used by the controller. Override with a fake in tests.
final Provider<MicCapturePort> micCaptureProvider = Provider<MicCapturePort>((
  ref,
) {
  final capture = RecordMicCapture();
  ref.onDispose(() => unawaited(capture.dispose()));
  return capture;
});

/// Socket connector used by the controller. Override with a fake in tests.
final Provider<MicUplinkConnector> micUplinkConnectorProvider =
    Provider<MicUplinkConnector>((ref) => connectMicUplink);

/// Clock used for the lease countdown. Override in tests for determinism.
final Provider<DateTime Function()> micNowProvider =
    Provider<DateTime Function()>((ref) => DateTime.now);

/// Projection of the [RoomState] fields the microphone UI displays.
///
/// The controller only reads this projection; it never derives DJ state or
/// captions from captured audio. Captions are supplied by the control plane.
final Provider<MicRoomContext> micRoomContextProvider =
    Provider<MicRoomContext>((ref) {
      final room = ref.watch(roomControllerProvider);
      return MicRoomContext(
        djState: room.djState,
        transcript: room.djTranscript,
      );
    });

/// Microphone uplink controller.
///
/// The provider is `autoDispose`: the Live page watches it, and when the page
/// is popped (no listeners remain) [Notifier.onDispose] stops capture, closes
/// the socket and calls `POST /mic/release`. Calling [MicController.end]
/// before navigating away is also supported and is idempotent.
final NotifierProvider<MicController, MicState> micControllerProvider =
    NotifierProvider.autoDispose<MicController, MicState>(MicController.new);

/// Owns the microphone lease, capture stream and uplink socket.
class MicController extends Notifier<MicState> {
  final Pcm16UplinkEncoder _encoder = Pcm16UplinkEncoder();

  late AppConfig _config;
  late MicCapturePort _capture;
  late MicUplinkConnector _connectUplink;
  late DateTime Function() _now;

  int _epoch = 0;
  bool _disposed = false;
  String? _leaseToken;
  DateTime? _leaseExpiresAt;
  RadioApi? _api;
  MicUplinkConnection? _uplink;
  StreamSubscription<List<int>>? _captureSubscription;
  StreamSubscription<Object?>? _uplinkSubscription;
  Timer? _tickTimer;
  Timer? _expiryTimer;
  Timer? _backgroundTimer;
  Future<void>? _acquireAttempt;

  @override
  MicState build() {
    _config = ref.watch(effectiveAppConfigProvider);
    _capture = ref.watch(micCaptureProvider);
    _connectUplink = ref.watch(micUplinkConnectorProvider);
    _now = ref.watch(micNowProvider);
    _disposed = false;

    final initialContext = ref.read(micRoomContextProvider);
    ref.listen<MicRoomContext>(micRoomContextProvider, (previous, next) {
      if (!ref.mounted) return;
      if (state.djState == next.djState &&
          state.transcript == next.transcript) {
        return;
      }
      state = state.copyWith(
        djState: next.djState,
        transcript: next.transcript,
      );
    });
    ref.onDispose(_onDispose);

    return MicState(
      djState: initialContext.djState,
      transcript: initialContext.transcript,
    );
  }

  void _onDispose() {
    _disposed = true;
    _epoch++;
    _cancelTimers();
    unawaited(_cleanupSession());
  }

  bool _isCurrent(int op) => !_disposed && ref.mounted && op == _epoch;

  /// Starts a microphone session: permission, lease, socket handshake and
  /// capture. Calling this while a session is already active is a no-op.
  Future<void> acquire() {
    if (!ref.mounted) return Future<void>.value();
    final status = state.status;
    if (status == MicStatus.acquiring ||
        status == MicStatus.onMic ||
        status == MicStatus.ending) {
      return _acquireAttempt ?? Future<void>.value();
    }

    final op = ++_epoch;
    state = state.copyWith(
      status: MicStatus.acquiring,
      expiresAt: null,
      remaining: Duration.zero,
      errorCode: null,
      errorMessage: null,
    );
    _encoder.reset();
    _encoder.gain = state.gain;

    late final Future<void> attempt;
    attempt = _runAcquire(op).whenComplete(() {
      if (identical(_acquireAttempt, attempt)) _acquireAttempt = null;
    });
    _acquireAttempt = attempt;
    return attempt;
  }

  /// Retries after a terminal state; identical to [acquire].
  Future<void> retry() => acquire();

  Future<void> _runAcquire(int op) async {
    try {
      final bool granted;
      try {
        granted = await _capture.requestPermission();
      } catch (_) {
        if (_isCurrent(op)) {
          state = state.copyWith(
            status: MicStatus.error,
            errorCode: 'MIC_PERMISSION_CHECK_FAILED',
            errorMessage: MicMessages.permissionCheckFailed,
          );
        }
        return;
      }
      if (!_isCurrent(op)) return;
      if (!granted) {
        state = state.copyWith(
          status: MicStatus.permissionDenied,
          errorCode: 'MIC_PERMISSION_DENIED',
          errorMessage: MicMessages.permissionDenied,
        );
        return;
      }

      final RadioApi api;
      try {
        api = await ref.read(radioApiProvider.future);
      } catch (_) {
        if (_isCurrent(op)) {
          state = state.copyWith(
            status: MicStatus.error,
            errorCode: 'MIC_ACQUIRE_FAILED',
            errorMessage: MicMessages.unknownError,
          );
        }
        return;
      }
      if (!_isCurrent(op)) return;

      final MicLeaseDto lease;
      try {
        lease = await api.acquireMic();
      } on RadioApiException catch (error) {
        if (!_isCurrent(op)) return;
        if (error.code == 'MIC_OCCUPIED') {
          state = state.copyWith(
            status: MicStatus.occupied,
            errorCode: 'MIC_OCCUPIED',
            errorMessage: MicMessages.occupied,
          );
        } else {
          state = state.copyWith(
            status: MicStatus.error,
            errorCode: error.code ?? 'MIC_ACQUIRE_FAILED',
            errorMessage: error.userMessage,
          );
        }
        return;
      } catch (_) {
        if (_isCurrent(op)) {
          state = state.copyWith(
            status: MicStatus.error,
            errorCode: 'MIC_ACQUIRE_FAILED',
            errorMessage: MicMessages.unknownError,
          );
        }
        return;
      }

      if (!_isCurrent(op)) {
        // The page left while the lease request was in flight. Give the
        // freshly issued lease back instead of leaking the microphone seat.
        await _releaseQuietly(api);
        return;
      }

      _api = api;
      _leaseToken = lease.micLeaseToken;
      _leaseExpiresAt = lease.expiresAt.toUtc();

      final remaining = _remainingAt(_now());
      if (remaining <= Duration.zero) {
        await _finishSession(
          op,
          MicStatus.expired,
          errorCode: 'MIC_LEASE_EXPIRED',
          errorMessage: MicMessages.expired,
        );
        return;
      }

      final Uri micUri;
      try {
        micUri = _config.micUri(lease.micLeaseToken);
      } catch (_) {
        await _finishSession(
          op,
          MicStatus.error,
          errorCode: 'MIC_UPLINK_FAILED',
          errorMessage: MicMessages.uplinkFailed,
        );
        return;
      }

      final MicUplinkConnection uplink;
      try {
        uplink = await _connectWithTimeout(micUri);
      } catch (_) {
        await _finishSession(
          op,
          MicStatus.error,
          errorCode: 'MIC_UPLINK_FAILED',
          errorMessage: MicMessages.uplinkFailed,
        );
        return;
      }
      if (!_isCurrent(op)) {
        try {
          await uplink.close();
        } catch (_) {
          // The page is already gone; release is handled by cleanup.
        }
        return;
      }
      _uplink = uplink;

      _uplinkSubscription = uplink.events.listen(
        (_) {},
        onError: (Object error, StackTrace stackTrace) =>
            _handleUplinkError(op),
        onDone: () => _handleUplinkDone(op),
      );

      try {
        _captureSubscription = _capture.startPcm16kMono().listen(
          (chunk) => _handlePcmChunk(op, chunk),
          onError: (Object error, StackTrace stackTrace) =>
              _handleCaptureError(op),
          onDone: () => _handleCaptureDone(op),
          cancelOnError: true,
        );
      } catch (_) {
        await _finishSession(
          op,
          MicStatus.error,
          errorCode: 'MIC_CAPTURE_FAILED',
          errorMessage: MicMessages.captureFailed,
        );
        return;
      }

      state = state.copyWith(
        status: MicStatus.onMic,
        expiresAt: _leaseExpiresAt,
        remaining: _ceilSeconds(remaining),
        errorCode: null,
        errorMessage: null,
      );
      _startLeaseTimers();
    } catch (_) {
      if (_isCurrent(op)) {
        await _finishSession(
          op,
          MicStatus.error,
          errorCode: 'MIC_ACQUIRE_FAILED',
          errorMessage: MicMessages.unknownError,
        );
      }
    }
  }

  /// Manually ends the session (button, system back, route pop).
  ///
  /// Stops capture, closes the uplink and calls `POST /mic/release`, then
  /// settles in [MicStatus.idle]. Safe to call in any state.
  Future<void> end() async {
    if (!ref.mounted) return;
    final status = state.status;
    if (status == MicStatus.ending) return;
    if (status == MicStatus.idle) return;

    if (status == MicStatus.acquiring) {
      // Invalidate the pending attempt first, then wait for it to unwind so a
      // late lease response can be released before another acquire can run.
      final pending = _acquireAttempt;
      _epoch++;
      _cancelTimers();
      state = state.copyWith(
        status: MicStatus.ending,
        errorCode: null,
        errorMessage: null,
      );
      await _cleanupSession();
      if (pending != null) {
        try {
          await pending;
        } catch (_) {
          // A failed pending attempt has already reported its own error.
        }
      }
      await _cleanupSession();
      if (!ref.mounted) return;
      state = state.copyWith(
        status: MicStatus.idle,
        expiresAt: null,
        remaining: Duration.zero,
        errorCode: null,
        errorMessage: null,
      );
      return;
    }

    if (status == MicStatus.onMic) {
      await _finishSession(_epoch, MicStatus.idle);
      return;
    }

    // Terminal (occupied / permissionDenied / expired / error): there is no
    // lease or capture left, so ending only resets the local state.
    state = state.copyWith(
      status: MicStatus.idle,
      expiresAt: null,
      remaining: Duration.zero,
      errorCode: null,
      errorMessage: null,
    );
  }

  /// App lifecycle hook for the Live page's `WidgetsBindingObserver`.
  ///
  /// Staying in the background for more than [micBackgroundGrace] ends the
  /// session; a quick app switch resumes normally and cancels the grace timer.
  void handleAppLifecycleState(AppLifecycleState lifecycle) {
    if (!ref.mounted) return;
    if (lifecycle == AppLifecycleState.paused) {
      if (state.status == MicStatus.onMic ||
          state.status == MicStatus.acquiring) {
        _backgroundTimer ??= Timer(micBackgroundGrace, () {
          _backgroundTimer = null;
          if (!ref.mounted) return;
          if (state.status == MicStatus.onMic ||
              state.status == MicStatus.acquiring) {
            unawaited(end());
          }
        });
      }
    } else if (lifecycle == AppLifecycleState.resumed) {
      _backgroundTimer?.cancel();
      _backgroundTimer = null;
    } else if (lifecycle == AppLifecycleState.detached) {
      _backgroundTimer?.cancel();
      _backgroundTimer = null;
      unawaited(end());
    }
  }

  /// Changes the pre-send input gain (0.0 to 2.0, clamped). 0 mutes by
  /// sending silence rather than touching the system volume.
  void setGain(double gain) {
    if (!ref.mounted) return;
    if (gain.isNaN) {
      throw ArgumentError.value(gain, 'gain', 'must not be NaN');
    }
    final clamped = gain.clamp(micMinGain, micMaxGain).toDouble();
    if (clamped == state.gain) return;
    _encoder.gain = clamped;
    state = state.copyWith(gain: clamped);
  }

  void _handlePcmChunk(int op, List<int> chunk) {
    if (!_isCurrent(op) || state.status != MicStatus.onMic) return;
    final frames = _encoder.add(chunk);
    for (final frame in frames) {
      final uplink = _uplink;
      if (uplink == null) return;
      try {
        uplink.send(frame);
      } catch (_) {
        unawaited(
          _finishSession(
            op,
            MicStatus.error,
            errorCode: 'MIC_UPLINK_FAILED',
            errorMessage: MicMessages.uplinkClosed,
          ),
        );
        return;
      }
    }
  }

  void _handleCaptureError(int op) {
    if (!_isCurrent(op)) return;
    unawaited(
      _finishSession(
        op,
        MicStatus.error,
        errorCode: 'MIC_CAPTURE_FAILED',
        errorMessage: MicMessages.captureFailed,
      ),
    );
  }

  void _handleCaptureDone(int op) {
    if (!_isCurrent(op) || state.status != MicStatus.onMic) return;
    unawaited(
      _finishSession(
        op,
        MicStatus.error,
        errorCode: 'MIC_CAPTURE_ENDED',
        errorMessage: MicMessages.captureEnded,
      ),
    );
  }

  void _handleUplinkError(int op) {
    if (!_isCurrent(op)) return;
    unawaited(
      _finishSession(
        op,
        MicStatus.error,
        errorCode: 'MIC_UPLINK_CLOSED',
        errorMessage: MicMessages.uplinkClosed,
      ),
    );
  }

  void _handleUplinkDone(int op) {
    if (!_isCurrent(op) || state.status != MicStatus.onMic) return;
    if (_uplink?.closeCode == 4403) {
      unawaited(
        _finishSession(
          op,
          MicStatus.expired,
          errorCode: 'MIC_LEASE_EXPIRED',
          errorMessage: MicMessages.expired,
        ),
      );
      return;
    }
    unawaited(
      _finishSession(
        op,
        MicStatus.error,
        errorCode: 'MIC_UPLINK_CLOSED',
        errorMessage: MicMessages.uplinkClosed,
      ),
    );
  }

  Future<void> _finishSession(
    int op,
    MicStatus finalStatus, {
    String? errorCode,
    String? errorMessage,
  }) async {
    if (!_isCurrent(op)) return;
    _epoch++;
    _cancelTimers();
    state = state.copyWith(
      status: MicStatus.ending,
      errorCode: null,
      errorMessage: null,
    );
    await _cleanupSession();
    if (!ref.mounted) return;
    state = state.copyWith(
      status: finalStatus,
      expiresAt: null,
      remaining: Duration.zero,
      errorCode: errorCode,
      errorMessage: errorMessage,
    );
  }

  Future<void> _cleanupSession() async {
    _cancelLeaseTimers();
    _backgroundTimer?.cancel();
    _backgroundTimer = null;

    final captureSubscription = _captureSubscription;
    _captureSubscription = null;
    final uplinkSubscription = _uplinkSubscription;
    _uplinkSubscription = null;
    final uplink = _uplink;
    _uplink = null;
    final api = _api;
    _api = null;
    final hadLease = _leaseToken != null;
    _leaseToken = null;
    _leaseExpiresAt = null;
    _encoder.reset();

    try {
      await _capture.stop();
    } catch (_) {
      // Local cleanup continues even if the platform recorder is unhappy.
    }
    if (captureSubscription != null) {
      unawaited(captureSubscription.cancel().catchError((Object error) {}));
    }
    if (uplinkSubscription != null) {
      unawaited(uplinkSubscription.cancel().catchError((Object error) {}));
    }
    if (uplink != null) {
      try {
        await uplink.close();
      } catch (_) {
        // Closing an already-closed socket is not an error worth surfacing.
      }
    }
    if (hadLease && api != null) {
      await _releaseQuietly(api);
    }
  }

  Future<void> _releaseQuietly(RadioApi api) async {
    try {
      await api.releaseMic();
    } catch (_) {
      // The server-side lease expires on its own; local state is already clean.
    }
  }

  Future<MicUplinkConnection> _connectWithTimeout(Uri uri) async {
    final connecting = _connectUplink(uri);
    try {
      return await connecting.timeout(micUplinkConnectTimeout);
    } on TimeoutException {
      unawaited(
        connecting.then((connection) async {
          try {
            await connection.close();
          } catch (_) {
            // The late connection is closed best-effort.
          }
        }, onError: (Object error, StackTrace stackTrace) {}),
      );
      rethrow;
    }
  }

  Duration _remainingAt(DateTime now) {
    final expiresAt = _leaseExpiresAt;
    if (expiresAt == null) return Duration.zero;
    final left = expiresAt.difference(now.toUtc());
    return left.isNegative ? Duration.zero : left;
  }

  Duration _ceilSeconds(Duration value) {
    return Duration(seconds: (value.inMicroseconds + 999999) ~/ 1000000);
  }

  void _startLeaseTimers() {
    _cancelLeaseTimers();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _handleTick();
    });
    final remaining = _remainingAt(_now());
    _expiryTimer = Timer(
      remaining > Duration.zero ? remaining : Duration.zero,
      _handleExpiryTimer,
    );
  }

  void _handleTick() {
    if (!ref.mounted || state.status != MicStatus.onMic) return;
    final remaining = _remainingAt(_now());
    if (remaining <= Duration.zero) {
      _expireNow();
      return;
    }
    final rounded = _ceilSeconds(remaining);
    if (rounded != state.remaining) {
      state = state.copyWith(remaining: rounded);
    }
  }

  void _handleExpiryTimer() {
    if (!ref.mounted || state.status != MicStatus.onMic) return;
    final remaining = _remainingAt(_now());
    if (remaining > Duration.zero) {
      _expiryTimer = Timer(remaining, _handleExpiryTimer);
      return;
    }
    _expireNow();
  }

  void _expireNow() {
    if (state.status != MicStatus.onMic) return;
    unawaited(
      _finishSession(
        _epoch,
        MicStatus.expired,
        errorCode: 'MIC_LEASE_EXPIRED',
        errorMessage: MicMessages.expired,
      ),
    );
  }

  void _cancelLeaseTimers() {
    _tickTimer?.cancel();
    _tickTimer = null;
    _expiryTimer?.cancel();
    _expiryTimer = null;
  }

  void _cancelTimers() {
    _cancelLeaseTimers();
    _backgroundTimer?.cancel();
    _backgroundTimer = null;
  }
}
