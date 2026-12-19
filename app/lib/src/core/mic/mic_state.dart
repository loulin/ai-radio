import '../models/models.dart';
import 'pcm16_framing.dart';

/// User-visible microphone session phase.
///
/// `acquiring` covers permission, lease acquisition and socket setup so the
/// UI can disable its primary action for the whole flow. The exceptional
/// states (`occupied`, `permissionDenied`, `expired`, `error`) are terminal
/// until the user retries or calls [MicController.end].
enum MicStatus {
  idle,
  acquiring,
  onMic,
  ending,
  occupied,
  permissionDenied,
  expired,
  error,
}

/// Fixed copy from `docs/mobile/ui-spec.md` / `ux-spec.md` for microphone
/// states. UI can use these strings or its own; they are never derived from
/// raw exception text.
abstract final class MicMessages {
  static const String acquiring = '正在接通…';
  static const String permissionDenied = '需要麦克风权限才能连麦。';
  static const String occupied = '另一个听众正在连麦';
  static const String expired = '本次连麦已结束。';
  static const String unknownError = '电波暂时走远了，稍后再试。';
  static const String uplinkFailed = '语音通道没有接通，请再试一次。';
  static const String uplinkClosed = '语音通道已断开，请再试一次。';
  static const String captureFailed = '麦克风暂时无法使用，请再试一次。';
  static const String captureEnded = '麦克风采集已中断，请再试一次。';
  static const String permissionCheckFailed = '无法读取麦克风权限，请再试一次。';
}

/// Immutable UI state of the microphone uplink.
class MicState {
  const MicState({
    this.status = MicStatus.idle,
    this.gain = micDefaultGain,
    this.expiresAt,
    this.remaining = Duration.zero,
    this.errorCode,
    this.errorMessage,
    this.djState = DjState.idle,
    this.transcript = '',
  });

  final MicStatus status;

  /// Input gain multiplier, 0.0 (mute) through 2.0 (200%).
  final double gain;

  /// Lease expiry supplied by `POST /mic/acquire`; null outside `onMic`.
  final DateTime? expiresAt;

  /// Ceiling of the time left before [expiresAt], refreshed every second.
  final Duration remaining;

  /// Stable machine-readable reason for [`status`] when it is not active.
  final String? errorCode;

  /// User-facing message for [`status`], fixed Chinese copy.
  final String? errorMessage;

  /// Latest DJ phase from [RoomState]; never derived from local audio.
  final DjState djState;

  /// Latest DJ transcript from [RoomState]; never generated locally.
  final String transcript;

  bool get isOnMic => status == MicStatus.onMic;
  bool get isBusy =>
      status == MicStatus.acquiring || status == MicStatus.ending;
  bool get isMuted => gain == 0;
  int get remainingSeconds => remaining.inSeconds;

  /// Alias used by widgets that also read `RoomState.djTranscript`.
  String get djTranscript => transcript;

  static const Object _unset = Object();

  MicState copyWith({
    MicStatus? status,
    double? gain,
    Object? expiresAt = _unset,
    Duration? remaining,
    Object? errorCode = _unset,
    Object? errorMessage = _unset,
    DjState? djState,
    String? transcript,
  }) {
    return MicState(
      status: status ?? this.status,
      gain: gain ?? this.gain,
      expiresAt: identical(expiresAt, _unset)
          ? this.expiresAt
          : expiresAt as DateTime?,
      remaining: remaining ?? this.remaining,
      errorCode: identical(errorCode, _unset)
          ? this.errorCode
          : errorCode as String?,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
      djState: djState ?? this.djState,
      transcript: transcript ?? this.transcript,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MicState &&
        other.status == status &&
        other.gain == gain &&
        other.expiresAt == expiresAt &&
        other.remaining == remaining &&
        other.errorCode == errorCode &&
        other.errorMessage == errorMessage &&
        other.djState == djState &&
        other.transcript == transcript;
  }

  @override
  int get hashCode => Object.hash(
    status,
    gain,
    expiresAt,
    remaining,
    errorCode,
    errorMessage,
    djState,
    transcript,
  );

  @override
  String toString() =>
      'MicState(status: $status, gain: $gain, remaining: ${remaining.inSeconds}s, '
      'errorCode: $errorCode, djState: $djState)';
}

/// Read-only projection of the [RoomState] fields the microphone UI needs.
///
/// Kept as its own immutable value so a controller test can override the
/// projection without constructing a whole room controller, and so the
/// microphone layer never writes to [RoomState].
class MicRoomContext {
  const MicRoomContext({this.djState = DjState.idle, this.transcript = ''});

  final DjState djState;
  final String transcript;

  @override
  bool operator ==(Object other) =>
      other is MicRoomContext &&
      other.djState == djState &&
      other.transcript == transcript;

  @override
  int get hashCode => Object.hash(djState, transcript);
}
