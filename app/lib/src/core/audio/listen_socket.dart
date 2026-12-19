import 'dart:async';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

/// The listen socket as seen by `PcmPlaybackEngine`: a stream of binary frames
/// and a close operation. Abstracted so the engine can be tested without a
/// real WebSocket server.
abstract interface class ListenSocket {
  /// Binary WebSocket messages. Text messages are ignored by the adapter.
  Stream<Uint8List> get frames;

  /// Closes the connection. Must be safe to call once.
  Future<void> close();
}

/// Opens a listen socket for [uri]. Implementations must complete only after
/// the connection is established, and complete with an error otherwise.
typedef ListenSocketConnector = Future<ListenSocket> Function(Uri uri);

/// Default connector backed by `web_socket_channel`.
Future<ListenSocket> connectListenSocket(Uri uri) async {
  final channel = WebSocketChannel.connect(uri);
  try {
    await channel.ready;
  } catch (_) {
    try {
      await channel.sink.close();
    } catch (_) {
      // The connection never became usable; closing is best-effort.
    }
    rethrow;
  }
  return _WebSocketListenSocket(channel);
}

class _WebSocketListenSocket implements ListenSocket {
  _WebSocketListenSocket(this._channel);

  final WebSocketChannel _channel;

  @override
  Stream<Uint8List> get frames => _channel.stream
      .where((message) => message is List<int>)
      .map<Uint8List>((message) {
        final bytes = message as List<int>;
        return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
      });

  @override
  Future<void> close() => _channel.sink.close();
}
