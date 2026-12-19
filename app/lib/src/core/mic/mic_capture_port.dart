import 'dart:async';

/// Platform-independent boundary for microphone capture.
///
/// The adapter is responsible for taking the platform's native audio format
/// down to the uplink contract: 16 kHz, one channel, signed PCM16
/// little-endian bytes. Framing and gain are applied above this boundary.
abstract class MicCapturePort {
  /// Asks the platform for microphone permission when necessary.
  ///
  /// Returns `true` when capture is allowed. Implementations must not show
  /// a second system dialog when permission is already granted; callers
  /// are responsible for only invoking this from an explicit user action.
  Future<bool> requestPermission();

  /// Starts capturing and returns a stream of PCM16 little-endian bytes.
  ///
  /// The stream may deliver arbitrarily sized chunks. Errors on the stream
  /// mean capture stopped unexpectedly; a done event means the platform
  /// ended the take (for example an interruption or a route change).
  Stream<List<int>> startPcm16kMono();

  /// Stops capture and releases the microphone. Must be safe to call when
  /// capture is not active.
  Future<void> stop();

  /// Releases long-lived recorder resources owned by the adapter.
  Future<void> dispose() async {}
}

/// Failure raised by a [MicCapturePort] implementation.
///
/// Callers translate this into a user-facing state; raw platform error text
/// is never shown in the UI.
class MicCaptureException implements Exception {
  const MicCaptureException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => 'MicCaptureException: $message';
}
