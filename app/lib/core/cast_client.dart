import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A Chromecast (or a TV with one built in) on the Wi-Fi.
class CastDevice {
  const CastDevice(this.name, this.host, this.port);
  final String name;
  final String host;
  final int port;
}

/// Something the TV said no to, in words for the screen.
class CastException implements Exception {
  const CastException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One message of the Cast protocol: a small protobuf (CastMessage), of which
/// this uses the text kind only.
class CastMessage {
  const CastMessage(this.source, this.destination, this.namespace, this.payload);
  final String source, destination, namespace, payload;

  /// The message with its length in front, as it goes over the wire.
  Uint8List encode() {
    final b = BytesBuilder();
    void varint(int v) {
      while (v > 127) {
        b.addByte(v & 127 | 128);
        v >>= 7;
      }
      b.addByte(v);
    }

    void text(int field, String s) {
      final u = utf8.encode(s);
      varint(field << 3 | 2);
      varint(u.length);
      b.add(u);
    }

    b.add(const [0x08, 0]); // protocol version 1.0
    text(2, source);
    text(3, destination);
    text(4, namespace);
    b.add(const [0x28, 0]); // the payload is text
    text(6, payload);
    final body = b.takeBytes();
    return Uint8List(4 + body.length)
      ..buffer.asByteData().setUint32(0, body.length)
      ..setAll(4, body);
  }

  static CastMessage decode(Uint8List b) {
    var i = 0;
    int varint() {
      var v = 0, shift = 0;
      while (true) {
        final x = b[i++];
        v |= (x & 127) << shift;
        if (x < 128) return v;
        shift += 7;
      }
    }

    final f = <int, String>{};
    while (i < b.length) {
      final key = varint();
      if (key & 7 == 0) {
        varint();
      } else if (key & 7 == 2) {
        final n = varint();
        if (key >> 3 != 7) f[key >> 3] = utf8.decode(Uint8List.sublistView(b, i, i + n), allowMalformed: true);
        i += n;
      } else {
        break;
      }
    }
    return CastMessage(f[2] ?? '', f[3] ?? '', f[4] ?? '', f[6] ?? '');
  }
}

/// Opens a web address on a Chromecast.
///
/// A Chromecast only runs apps registered with Google. DashCast is a public one
/// that opens whatever address it's sent (docs/tv-review.md, "Getting it on the
/// TV"). The TV then gets the review straight from this phone over the Wi-Fi.
class CastClient {
  CastClient._(this._socket) {
    _socket.listen(_onData, onError: (_) => _end(), onDone: _end, cancelOnError: true);
  }

  static const app = '84912283';
  static const _dash = 'urn:x-cast:com.madmod.dashcast';
  static const _connection = 'urn:x-cast:com.google.cast.tp.connection';
  static const _heartbeat = 'urn:x-cast:com.google.cast.tp.heartbeat';
  static const _receiver = 'urn:x-cast:com.google.cast.receiver';
  static const _me = 'sender-catchlog', _tv = 'receiver-0';

  final Socket _socket;
  final _closed = Completer<void>();
  final _buffer = BytesBuilder();
  final _waiting = <int, Completer<Map<String, dynamic>>>{};
  final _status = StreamController<Map<String, dynamic>>.broadcast();
  Timer? _beat;
  int _request = 0;
  String? _session;

  /// Done when the TV or the Wi-Fi drops the connection, or after [stop].
  Future<void> get closed => _closed.future;

  bool get isOpen => !_closed.isCompleted;

  // Chromecasts sign their own certificates, so there's nothing to check them
  // against. Only the review's address goes over it.
  static Future<Socket> _tls(CastDevice d) =>
      SecureSocket.connect(d.host, d.port, onBadCertificate: (_) => true, timeout: const Duration(seconds: 6));

  static Future<CastClient> connect(CastDevice d, {Future<Socket> Function(CastDevice d) open = _tls}) async {
    try {
      final c = CastClient._(await open(d));
      c._send(_tv, _connection, {'type': 'CONNECT'});
      c._beat = Timer.periodic(const Duration(seconds: 5), (_) => c._send(_tv, _heartbeat, {'type': 'PING'}));
      return c;
    } on IOException {
      throw CastException("${d.name} didn't answer.");
    }
  }

  /// Starts DashCast on the TV and has it open [url].
  Future<void> show(String url) async {
    final up = _status.stream.map(_dashcast).firstWhere((a) => a != null);
    unawaited(up.then((_) {}, onError: (_) {}));
    final answer = await _ask({'type': 'LAUNCH', 'appId': app});
    if (answer['type'] == 'LAUNCH_ERROR' || answer['type'] == 'INVALID_REQUEST') {
      throw const CastException("The TV couldn't open the review.");
    }
    final Map<String, dynamic> a;
    try {
      a = _dashcast(answer) ?? (await up.timeout(const Duration(seconds: 20)))!;
    } catch (_) {
      throw const CastException("The TV couldn't open the review.");
    }
    _session = a['sessionId'] as String?;
    final to = a['transportId'] as String;
    _send(to, _connection, {'type': 'CONNECT'});
    // "force" opens the address itself. Without it, it would be in a frame on an
    // https page, where a browser won't load plain http.
    _send(to, _dash, {'url': url, 'force': true, 'reload': false, 'reload_time': 0, 'sessionId': _session});
  }

  /// DashCast in a status, once it's ready for messages.
  static Map<String, dynamic>? _dashcast(Map<String, dynamic> m) {
    final status = m['status'];
    final apps = status is Map ? status['applications'] : null;
    for (final a in apps is List ? apps : const []) {
      if (a is! Map<String, dynamic> || a['appId'] != app || a['transportId'] is! String) continue;
      final spaces = a['namespaces'];
      if (spaces is List && spaces.any((n) => n is Map && n['name'] == _dash)) return a;
    }
    return null;
  }

  /// Takes the review off the TV and hangs up. On a new connection it finds
  /// the review an earlier one left there.
  Future<void> stop() async {
    try {
      if (_session == null && isOpen) {
        final s = await _ask({'type': 'GET_STATUS'}).timeout(const Duration(seconds: 2));
        _session = _dashcast(s)?['sessionId'] as String?;
      }
      if (_session != null && isOpen) {
        await _ask({'type': 'STOP', 'sessionId': _session}).timeout(const Duration(seconds: 2));
      }
    } catch (_) {
      // hanging up all the same
    }
    _end();
  }

  Future<Map<String, dynamic>> _ask(Map<String, Object?> m) async {
    final id = ++_request, c = _waiting[id] = Completer<Map<String, dynamic>>();
    _send(_tv, _receiver, {...m, 'requestId': id});
    try {
      return await c.future.timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw const CastException("The TV didn't answer.");
    } finally {
      _waiting.remove(id);
    }
  }

  void _send(String to, String namespace, Map<String, Object?> m) {
    if (_closed.isCompleted) return;
    try {
      _socket.add(CastMessage(_me, to, namespace, jsonEncode(m)).encode());
    } catch (_) {
      _end();
    }
  }

  void _onData(Uint8List data) {
    _buffer.add(data);
    var b = _buffer.takeBytes();
    while (b.length >= 4) {
      final n = ByteData.sublistView(b).getUint32(0);
      if (n > 1 << 20) return _end(); // not a Chromecast
      if (b.length < 4 + n) break;
      try {
        _onMessage(CastMessage.decode(Uint8List.sublistView(b, 4, 4 + n)));
      } catch (_) {
        // not one of ours
      }
      b = Uint8List.sublistView(b, 4 + n);
    }
    _buffer.add(b);
  }

  void _onMessage(CastMessage m) {
    final j = jsonDecode(m.payload);
    if (j is! Map<String, dynamic>) return;
    if (j['type'] == 'PING') return _send(m.source, _heartbeat, {'type': 'PONG'});
    if (m.namespace == _connection && j['type'] == 'CLOSE' && m.source == _tv) return _end();
    if (m.namespace != _receiver) return;
    _waiting[j['requestId']]?.complete(j);
    _waiting.remove(j['requestId']);
    if (!_status.isClosed) _status.add(j);
  }

  void _end() {
    if (_closed.isCompleted) return;
    _closed.complete();
    _beat?.cancel();
    for (final c in _waiting.values) {
      c.completeError(const CastException('The TV hung up.'));
    }
    _waiting.clear();
    unawaited(_status.close());
    _socket.destroy();
  }
}
