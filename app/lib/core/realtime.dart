import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'models.dart';

enum LinkState { offline, connecting, online }

/// WebSocket link to the server. Authenticates with the first message (the
/// token never appears in the URL), reconnects with backoff, and exposes
/// server events as a stream.
class RealtimeLink {
  RealtimeLink({required this.baseUrl, required this.token});

  final String baseUrl;
  final String token;

  final _events = StreamController<RealtimeEvent>.broadcast();
  final ValueNotifier<LinkState> state = ValueNotifier(LinkState.offline);
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _retry;
  Timer? _ping;
  int _attempt = 0;
  bool _closed = false;

  Stream<RealtimeEvent> get events => _events.stream;

  Uri get _wsUri {
    final u = Uri.parse(baseUrl);
    return u.replace(scheme: u.scheme == 'https' ? 'wss' : 'ws', path: '${u.path}/v1/ws'.replaceAll('//', '/'));
  }

  Future<void> connect() async {
    if (_closed) return;
    _retry?.cancel();
    state.value = LinkState.connecting;
    try {
      final ch = WebSocketChannel.connect(_wsUri);
      await ch.ready.timeout(const Duration(seconds: 15));
      _channel = ch;
      ch.sink.add(jsonEncode({'type': 'auth', 'token': token}));
      _sub = ch.stream.listen(_onMessage, onDone: _onClosed, onError: (_) => _onClosed(), cancelOnError: true);
    } catch (_) {
      _scheduleRetry();
    }
  }

  void _onMessage(dynamic raw) {
    if (raw is! String) return;
    Json msg;
    try {
      msg = jMap(jsonDecode(raw));
    } catch (_) {
      return;
    }
    switch (jStr(msg['type'])) {
      case 'ready':
        _attempt = 0;
        state.value = LinkState.online;
        _ping?.cancel();
        _ping = Timer.periodic(const Duration(seconds: 30), (_) => send({'type': 'ping'}));
        _events.add(const RealtimeEvent('link.ready', <String, dynamic>{}));
      case 'event':
        _events.add(RealtimeEvent(jStr(msg['event']), jMap(msg['data'])));
      default:
        break;
    }
  }

  void _onClosed() {
    final code = _channel?.closeCode;
    _ping?.cancel();
    _sub?.cancel();
    _channel = null;
    if (_closed) return;
    state.value = LinkState.offline;
    if (code == 4003) {
      _events.add(const RealtimeEvent('link.unauthorized', <String, dynamic>{}));
      return;
    }
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (_closed) return;
    state.value = LinkState.offline;
    _attempt = min(_attempt + 1, 6);
    final seconds = min(60, pow(2, _attempt).toInt()) + Random().nextInt(3);
    _retry = Timer(Duration(seconds: seconds), connect);
  }

  /// Reconnect immediately, e.g. when the app returns to the foreground.
  void nudge() {
    if (state.value == LinkState.offline && !_closed) {
      _attempt = 0;
      connect();
    }
  }

  void send(Json msg) {
    final ch = _channel;
    if (ch == null) return;
    try {
      ch.sink.add(jsonEncode(msg));
    } catch (_) {}
  }

  Future<void> close() async {
    _closed = true;
    _retry?.cancel();
    _ping?.cancel();
    await _sub?.cancel();
    await _channel?.sink.close();
    state.value = LinkState.offline;
    await _events.close();
  }
}
