import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'realtime_socket.dart';

class _WebRealtimeConnection implements RealtimeConnection {
  final web.WebSocket _socket;
  final StreamController<String> _controller = StreamController<String>();
  bool _closed = false;

  _WebRealtimeConnection(this._socket) {
    _socket.onmessage = ((web.MessageEvent event) {
      if (_closed || _controller.isClosed) return;
      final data = event.data;
      if (data.isA<JSString>()) {
        _controller.add((data as JSString).toDart);
      }
    }).toJS;

    _socket.onerror = ((web.Event _) {
      if (_closed || _controller.isClosed) return;
      _controller.addError(Exception('WebSocket-Verbindungsfehler'));
    }).toJS;

    _socket.onclose = ((web.CloseEvent _) {
      if (!_controller.isClosed) {
        _controller.close();
      }
    }).toJS;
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

  socket.onopen = ((web.Event _) {
    if (!completer.isCompleted) {
      completer.complete(_WebRealtimeConnection(socket));
    }
  }).toJS;

  socket.onerror = ((web.Event _) {
    if (!completer.isCompleted) {
      completer.completeError(Exception('WebSocket konnte nicht geöffnet werden'));
    }
  }).toJS;

  socket.onclose = ((web.CloseEvent _) {
    if (!completer.isCompleted) {
      completer.completeError(Exception('WebSocket vorzeitig geschlossen'));
    }
  }).toJS;

  return completer.future.timeout(const Duration(seconds: 10));
}
