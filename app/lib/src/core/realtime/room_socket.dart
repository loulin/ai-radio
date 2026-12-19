import 'dart:async';
import 'dart:developer' as developer;

import 'package:web_socket_channel/web_socket_channel.dart';

import 'room_event.dart';

/// Minimal socket abstraction so tests can supply an in-memory fake.
abstract interface class RoomSocketChannel {
  Stream<dynamic> get stream;
  Future<void> get ready;
  Future<void> close();
}

typedef RoomSocketConnector = RoomSocketChannel Function(Uri uri);

class _WebSocketChannelAdapter implements RoomSocketChannel {
  _WebSocketChannelAdapter(this._channel);

  final WebSocketChannel _channel;

  @override
  Stream<dynamic> get stream => _channel.stream;

  @override
  Future<void> get ready => _channel.ready;

  @override
  Future<void> close() => _channel.sink.close();
}

/// Default connector backed by `package:web_socket_channel`.
RoomSocketChannel connectRoomSocket(Uri uri) =>
    _WebSocketChannelAdapter(WebSocketChannel.connect(uri));

void _defaultDiagnostic(String message) {
  developer.log(message, name: 'ai_radio.room_socket');
}

/// One control-plane WebSocket connection.
///
/// The socket only decodes frames into a broadcast [Stream] of [RoomEvent]s;
/// it never writes UI state. Reconnect policy and state reduction live in the
/// room controller. Malformed and unknown events are dropped with a diagnostic.
class RoomSocket {
  RoomSocket({
    required this.uri,
    RoomSocketConnector? connector,
    this.onDiagnostic,
  }) : _connector = connector ?? connectRoomSocket;

  final Uri uri;
  final RoomSocketConnector _connector;
  final void Function(String message)? onDiagnostic;

  final StreamController<RoomEvent> _events =
      StreamController<RoomEvent>.broadcast();
  final StreamController<Object> _errors = StreamController<Object>.broadcast();

  RoomSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Future<void>? _disposeFuture;
  bool _connected = false;
  bool _disposed = false;

  /// Decoded events. The stream closes when the underlying socket closes.
  Stream<RoomEvent> get events => _events.stream;

  /// Transport-level errors (ready failures and stream errors).
  Stream<Object> get errors => _errors.stream;

  bool get isConnected => _connected;
  bool get isDisposed => _disposed;

  /// Opens the connection. Completes once the WebSocket handshake is ready.
  ///
  /// Events that arrive immediately after the handshake are already delivered
  /// to [events]. Throws when the handshake fails.
  Future<void> connect() async {
    if (_disposed) throw StateError('RoomSocket is disposed');
    if (_channel != null) throw StateError('RoomSocket.connect() called twice');

    final channel = _connector(uri);
    _channel = channel;
    late final StreamSubscription<dynamic> subscription;
    subscription = channel.stream.listen(
      _handleFrame,
      onError: (Object error, StackTrace stackTrace) {
        if (identical(_subscription, subscription)) _emitError(error);
      },
      onDone: () {
        if (identical(_subscription, subscription)) _handleDone();
      },
      cancelOnError: false,
    );
    _subscription = subscription;

    try {
      await channel.ready;
    } catch (error) {
      _emitError(error);
      rethrow;
    }

    if (_disposed) {
      await dispose();
      return;
    }
    _connected = true;
  }

  void _handleFrame(dynamic frame) {
    if (_disposed) return;
    final event = decodeRoomEvent(
      frame,
      onDiagnostic: onDiagnostic ?? _defaultDiagnostic,
    );
    if (event != null && !_events.isClosed) {
      _events.add(event);
    }
  }

  void _emitError(Object error) {
    _connected = false;
    if (!_errors.isClosed) _errors.add(error);
  }

  void _handleDone() {
    _connected = false;
    if (!_events.isClosed) unawaited(_events.close());
    if (!_errors.isClosed) unawaited(_errors.close());
  }

  /// Cancels subscriptions, closes the channel and closes both streams.
  Future<void> dispose() {
    return _disposeFuture ??= _dispose();
  }

  Future<void> _dispose() async {
    _disposed = true;
    _connected = false;
    final subscription = _subscription;
    _subscription = null;
    final channel = _channel;
    _channel = null;

    // Start both teardown operations before awaiting either so a slow
    // cancellation can never delay closing the channel.
    Future<void>? cancelFuture;
    if (subscription != null) {
      try {
        cancelFuture = subscription.cancel();
      } catch (_) {
        // Disposal must not surface transport errors.
      }
    }
    Future<void>? closeFuture;
    if (channel != null) {
      try {
        closeFuture = channel.close();
      } catch (_) {
        // Disposal must not surface transport errors.
      }
    }
    if (cancelFuture != null) {
      try {
        await cancelFuture;
      } catch (_) {
        // Disposal must not surface transport errors.
      }
    }
    if (closeFuture != null) {
      try {
        await closeFuture;
      } catch (_) {
        // Disposal must not surface transport errors.
      }
    }
    if (!_events.isClosed) await _events.close();
    if (!_errors.isClosed) await _errors.close();
  }
}
