import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Serves the TV review from the phone, only while its screen is open: to the
/// app's own web view, and to a TV's or laptop's browser on the same Wi-Fi once
/// [shared] is on (docs/tv-review.md). Nothing goes to the internet.
///
/// Everything sits behind a four-digit code in the address, so someone else on
/// the Wi-Fi can't just open it, and [_maxWrong] wrong codes switch sharing off.
class ReviewServer {
  ReviewServer._(this._server, this.code, this._page, this._photo, this._script, this._voice);

  final HttpServer _server;
  final String code;
  final String Function() _page;
  final Future<Uint8List?> Function(int index) _photo;
  final Future<Uint8List> Function(String name) _script;
  final Future<Uint8List?> Function(int session, int line)? _voice;

  /// The page's own scripts, which it loads only for a session fished from one
  /// spot on the shore. Nothing else is given out by name.
  static const scripts = {'rocks.js', 'rocks_scene.js', 'rocks_sky.js', 'three.module.min.js'};

  /// The pictures of the bottom (tools/make_review_bed.py).
  static final bed = RegExp(r'^bed-[a-z0-9-]+\.webp$');

  /// Answer other devices on the Wi-Fi too.
  bool shared = false;
  int _wrong = 0;
  static const _maxWrong = 30;

  static Future<ReviewServer> start({
    required String Function() page,
    required Future<Uint8List?> Function(int index) photo,
    required Future<Uint8List> Function(String name) script,
    Future<Uint8List?> Function(int session, int line)? voice, // a WAV
    int port = 8080,
  }) async {
    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    } on SocketException {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0); // something else has it
    }
    final s = ReviewServer._(server, '${1000 + Random.secure().nextInt(9000)}', page, photo, script, voice);
    server.listen((r) => unawaited(s._answer(r)), onError: (_) {});
    return s;
  }

  int get port => _server.port;
  String get localUrl => 'http://127.0.0.1:$port/$code/';
  String urlOn(String address) => 'http://$address:$port/$code';

  /// What a Chromecast opens: the review, taking its button presses from here.
  String tvUrlOn(String address) => 'http://$address:$port/$code/?tv';

  /// The keys pressed on the phone for the review on the TV, which asks for the
  /// ones after those it has had.
  final _keys = <String>[];
  Completer<void> _pressed = Completer();
  Completer<void> _watch = Completer();

  /// Done once a TV has the review running and asks for keys.
  Future<void> nextWatch() => (_watch = Completer()).future;

  void press(String key) {
    _keys.add(key);
    _pressed.complete();
    _pressed = Completer();
  }

  /// The keys after the first [after], waiting a while for one. With no
  /// [after], where to start from.
  Future<String> _keysAfter(int? after) async {
    if (!_watch.isCompleted) _watch.complete();
    if (after != null && after >= _keys.length) {
      await _pressed.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    }
    final from = (after ?? _keys.length).clamp(0, _keys.length);
    return jsonEncode({'n': _keys.length, 'keys': _keys.sublist(from)});
  }

  Future<void> close() => _server.close(force: true);

  Future<void> _answer(HttpRequest r) async {
    final res = r.response;
    try {
      final own = r.connectionInfo?.remoteAddress.isLoopback ?? false;
      final path = r.uri.pathSegments;
      if (!own && !shared) {
        res.statusCode = HttpStatus.forbidden;
      } else if (path.isEmpty || path.first != code) {
        // browsers ask for an icon by themselves
        if (!own && path.isNotEmpty && path.first != 'favicon.ico' && ++_wrong >= _maxWrong) shared = false;
        res.statusCode = HttpStatus.notFound;
      } else if (path.length == 1) {
        await res.redirect(Uri(path: '/$code/')); // so the page's own links start in the right place
        return;
      } else if (path.length == 2 && path[1].isEmpty) {
        res.headers
          ..contentType = ContentType.html
          ..set(HttpHeaders.cacheControlHeader, 'no-store');
        res.write(_page());
      } else if (path.length == 2 && path[1] == 'keys') {
        final keys = await _keysAfter(int.tryParse(r.uri.queryParameters['after'] ?? ''));
        res.headers
          ..contentType = ContentType.json
          ..set(HttpHeaders.cacheControlHeader, 'no-store');
        res.write(keys);
      } else if (path.length == 2 && bed.hasMatch(path[1])) {
        final bytes = await _script(path[1]);
        res.headers.contentType = ContentType('image', 'webp');
        res.add(bytes);
      } else if (path.length == 2 && scripts.contains(path[1])) {
        final bytes = await _script(path[1]);
        res.headers.contentType = ContentType('text', 'javascript', charset: 'utf-8');
        res.add(bytes);
      } else if (path.length == 4 && path[1] == 'v') {
        final s = int.tryParse(path[2]), n = int.tryParse(path[3]);
        final bytes = s == null || n == null ? null : await _voice?.call(s, n);
        if (bytes == null) {
          res.statusCode = HttpStatus.notFound;
        } else {
          res.headers.contentType = ContentType('audio', 'wav');
          res.add(bytes);
        }
      } else {
        final i = path.length == 3 && path[1] == 'p' ? int.tryParse(path[2]) : null;
        final bytes = i == null ? null : await _photo(i);
        if (bytes == null) {
          res.statusCode = HttpStatus.notFound;
        } else {
          res.headers.contentType = ContentType('image', 'jpeg');
          res.add(bytes);
        }
      }
    } catch (_) {
      try {
        res.statusCode = HttpStatus.internalServerError;
      } catch (_) {
        // the answer had already begun
      }
    }
    try {
      await res.close();
    } catch (_) {
      // the browser went away
    }
  }
}

/// This phone's address on the Wi-Fi, or null when it isn't on one.
Future<String?> wifiAddress() async {
  final all = await NetworkInterface.list(type: InternetAddressType.IPv4);
  bool private(String a) =>
      a.startsWith('192.168.') || a.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(a);
  // Wi-Fi, or the phone's own hotspot; never the mobile network, which can use private addresses too.
  for (final i in all) {
    if (!RegExp(r'^(wlan|swlan|ap|eth|en)').hasMatch(i.name)) continue;
    for (final a in i.addresses) {
      if (private(a.address)) return a.address;
    }
  }
  return null;
}
