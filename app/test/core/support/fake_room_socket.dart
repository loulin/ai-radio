import 'dart:async';

import 'package:ai_radio/src/core/realtime/room_socket.dart';

/// In-memory [RoomSocketChannel] used instead of a real WebSocket.
class FakeRoomSocketChannel implements RoomSocketChannel {
  FakeRoomSocketChannel({bool autoReady = true}) {
    if (autoReady) _ready.complete();
  }

  final StreamController<dynamic> _controller =
      StreamController<dynamic>.broadcast();
  final Completer<void> _ready = Completer<void>();

  bool closed = false;
  int closeCalls = 0;

  @override
  Stream<dynamic> get stream => _controller.stream;

  @override
  Future<void> get ready => _ready.future;

  @override
  Future<void> close() async {
    closed = true;
    closeCalls++;
    if (!_controller.isClosed) await _controller.close();
  }

  void completeReady() {
    if (!_ready.isCompleted) _ready.complete();
  }

  void failReady(Object error) {
    if (!_ready.isCompleted) _ready.completeError(error);
  }

  void emitFrame(Object? frame) {
    if (!_controller.isClosed) _controller.add(frame);
  }

  void emitError(Object error) {
    if (!_controller.isClosed) _controller.addError(error);
  }

  Future<void> closeFromServer() async {
    if (!_controller.isClosed) await _controller.close();
  }
}
