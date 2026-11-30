import 'dart:async';
import 'dart:io';

import 'realtime_socket.dart';

class _IoRealtimeConnection implements RealtimeConnection {
  final WebSocket _socket;
  final StreamController<String> _controller = StreamController<String>();
  StreamSubscription<dynamic>? _sub;

  _IoRealtimeConnection(this._socket) {
    _socket.pingInterval = const Duration(seconds: 25);
    _sub = _socket.listen(
      (event) {
        if (event is String && !_controller.isClosed) {
          _controller.add(event);
        }
      },
      onError: (Object err) {
        if (!_controller.isClosed) {
          _controller.addError(err);
        }
      },
      onDone: () {
        if (!_controller.isClosed) {
          _controller.close();
        }
      },
      cancelOnError: false,
    );
  }

  @override
  Stream<String> get messages => _controller.stream;

  @override
  Future<void> close() async {
    await _sub?.cancel();
    try {
      await _socket.close();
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
  final headers = <String, dynamic>{};
  if (token != null && token.isNotEmpty) {
    headers['Authorization'] = 'Bearer $token';
  }
  final socket = await WebSocket.connect(url, headers: headers)
      .timeout(const Duration(seconds: 10));
  return _IoRealtimeConnection(socket);
}
