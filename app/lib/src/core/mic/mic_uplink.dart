import 'dart:async';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

/// One logical connection to the media worker microphone WebSocket.
///
/// Kept deliberately small so tests can substitute an in-memory fake
/// instead of opening a real socket.
abstract interface class MicUplinkConnection {
  /// Server frames, transport errors and the close event.
  Stream<Object?> get events;

  /// Sends one binary PCM16 frame (normally 640 bytes).
  void send(Uint8List frame);

  /// Closes the connection. Must be safe to call more than once.
  Future<void> close();

  /// Close code after [events] ends, when the transport exposes one.
  int? get closeCode;

  /// Close reason after [events] ends, when the transport exposes one.
  String? get closeReason;
}

/// Opens a microphone uplink connection for [uri].
typedef MicUplinkConnector = Future<MicUplinkConnection> Function(Uri uri);

/// Builds `/ws/media/rooms/{roomSlug}/mic?token=...` from the media base URI.
///
/// HTTP(S) base URIs are promoted to WS(S); already-WS schemes are kept.
Uri buildMicUplinkUri({
  required Uri mediaBaseUri,
  required String roomSlug,
  required String token,
}) {
  final scheme = switch (mediaBaseUri.scheme) {
    'http' => 'ws',
    'https' => 'wss',
    'ws' => 'ws',
    'wss' => 'wss',
    _ => throw ArgumentError.value(
      mediaBaseUri.scheme,
      'mediaBaseUri',
      'must use http, https, ws or wss',
    ),
  };
  var basePath = mediaBaseUri.path;
  while (basePath.endsWith('/')) {
    basePath = basePath.substring(0, basePath.length - 1);
  }
  final encodedSlug = Uri.encodeComponent(roomSlug);
  return mediaBaseUri
      .replace(
        scheme: scheme,
        path: '$basePath/ws/media/rooms/$encodedSlug/mic',
        queryParameters: {'token': token},
      )
      .removeFragment();
}

/// [MicUplinkConnection] over `web_socket_channel`'s cross-platform channel.
class WebSocketMicUplinkConnection implements MicUplinkConnection {
  WebSocketMicUplinkConnection(this._channel);

  final WebSocketChannel _channel;

  @override
  Stream<Object?> get events => _channel.stream;

  @override
  void send(Uint8List frame) => _channel.sink.add(frame);

  @override
  Future<void> close() async {
    try {
      await _channel.sink.close(1000, 'mic ended');
    } catch (_) {
      // The peer may already have closed the socket; local cleanup is done.
    }
  }

  @override
  int? get closeCode => _channel.closeCode;

  @override
  String? get closeReason => _channel.closeReason;
}

/// Default connector: connects, waits for the upgrade handshake to finish
/// and returns the channel wrapper.
Future<MicUplinkConnection> connectMicUplink(Uri uri) async {
  final channel = WebSocketChannel.connect(uri);
  try {
    await channel.ready;
  } catch (_) {
    try {
      await channel.sink.close();
    } catch (_) {
      // Ignore secondary cleanup failures and surface the handshake error.
    }
    rethrow;
  }
  return WebSocketMicUplinkConnection(channel);
}
