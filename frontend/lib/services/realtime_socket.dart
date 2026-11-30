import 'dart:async';

import 'realtime_socket_io.dart'
    if (dart.library.js_interop) 'realtime_socket_web.dart' as impl;

abstract class RealtimeConnection {
  Stream<String> get messages;
  Future<void> close();
}

Future<RealtimeConnection> connectRealtimeSocket({
  required String url,
  String? token,
}) {
  return impl.connectRealtimeSocketImpl(url: url, token: token);
}
