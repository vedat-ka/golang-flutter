import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'realtime_socket.dart';

class _WebRealtimeConnection implements RealtimeConnection {
  final web.WebSocket _socket;
  final StreamController<String> _controller = StreamController<String>();
  bool _closed = false;

  _WebRealtimeConnection(this._socket);

  void handleMessage(web.MessageEvent event) {
    if (_closed || _controller.isClosed) return;
    final data = event.data;
    if (data != null && data.isA<JSString>()) {
      _controller.add((data as JSString).toDart);
    }
  }

  void handleError() {
    if (_closed || _controller.isClosed) return;
    _controller.addError(Exception('WebSocket-Verbindungsfehler'));
  }

  void handleClose() {
    if (!_controller.isClosed) {
      _controller.close();
    }
  }

  @override
  Stream<String> get messages => _controller.stream;

  @override
  Future<void> close() async {
    _closed = true;
    try {
      _socket.close();
    } catch (_) {}
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }
}

Future<RealtimeConnection> connectRealtimeSocketImpl({
  required String url,
  String? token,
}) async {
  final completer = Completer<RealtimeConnection>();
  final socket = web.WebSocket(url);
  final connection = _WebRealtimeConnection(socket);

  // Message-Handler direkt vor onopen registrieren, damit keine frühen Frames verloren gehen
  socket.onmessage = ((web.MessageEvent event) {
    connection.handleMessage(event);
  }).toJS;

  socket.onopen = ((web.Event _) {
    if (!completer.isCompleted) {
      completer.complete(connection);
    }
  }).toJS;

  socket.onerror = ((web.Event _) {
    if (!completer.isCompleted) {
      completer.completeError(Exception('WebSocket konnte nicht geöffnet werden'));
    } else {
      connection.handleError();
    }
  }).toJS;

  socket.onclose = ((web.CloseEvent _) {
    if (!completer.isCompleted) {
      completer.completeError(Exception('WebSocket vorzeitig geschlossen'));
    } else {
      connection.handleClose();
    }
  }).toJS;

  return completer.future.timeout(const Duration(seconds: 10));
}
