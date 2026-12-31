/// Where the water is, so a track on land can be told from one afloat
/// ([waysOf] in ways.dart). Two sources: the built-in map of Sydenham Inlet,
/// and OpenFreeMap's tiles anywhere else.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// How far a place is from the water's edge in metres: more than 0 on the
/// water, less on land, at most [shoreFarM] either way. Null where the map
/// isn't known.
typedef Shore = double? Function(double lat, double lon);

const double shoreFarM = 60;

const _world = 40075016.686;
double _mercX(double lon) => lon / 360 + 0.5;
double _mercY(double lat) => 0.5 - math.log(math.tan(math.pi / 4 + lat * math.pi / 360)) / (2 * math.pi);

/// Shapes of water, each a list of rings, in units of a square [size] across.
class WaterShapes {
  WaterShapes(this.size, List<List<List<double>>> shapes, {this.clipped = false}) {
    for (final (n, rings) in shapes.indexed) {
      for (final r in rings) {
        for (var i = 0; i + 1 < r.length; i += 2) {
          final j = (i + 2) % r.length;
          _add(n, r[i], r[i + 1], r[j], r[j + 1]);
        }
      }
    }
  }

  final double size;

  /// Cut from a larger map, so an edge along the outside isn't a shore.
  final bool clipped;
  static const _rows = 256;
  late final _row = List.generate(_rows, (_) => <int>[]);
  final _shape = <int>[];
  final _xy = <double>[];

  int _rowOf(double y) => (y / size * _rows).floor().clamp(0, _rows - 1);

  void _add(int shape, double ax, double ay, double bx, double by) {
    if (ax == bx && ay == by) return;
    final n = _shape.length;
    _shape.add(shape);
    _xy.addAll([ax, ay, bx, by]);
    for (var r = _rowOf(math.min(ay, by)); r <= _rowOf(math.max(ay, by)); r++) {
      _row[r].add(n);
    }
  }

  bool _outside(double ax, double ay, double bx, double by) =>
      (ax <= 0 && bx <= 0) || (ay <= 0 && by <= 0) || (ax >= size && bx >= size) || (ay >= size && by >= size);

  /// The distance to the edge at ([x], [y]), with [m] metres to a unit.
  double distance(double x, double y, double m) {
    final crossings = <int, int>{};
    for (final n in _row[_rowOf(y)]) {
      final ax = _xy[4 * n], ay = _xy[4 * n + 1], bx = _xy[4 * n + 2], by = _xy[4 * n + 3];
      if ((ay > y) != (by > y) && x < ax + (y - ay) / (by - ay) * (bx - ax)) {
        crossings[_shape[n]] = (crossings[_shape[n]] ?? 0) + 1;
      }
    }
    final wet = crossings.values.any((c) => c.isOdd);
    final far = shoreFarM / m;
    var best = far * far;
    for (var r = _rowOf(y - far); r <= _rowOf(y + far); r++) {
      for (final n in _row[r]) {
        final ax = _xy[4 * n], ay = _xy[4 * n + 1], bx = _xy[4 * n + 2], by = _xy[4 * n + 3];
        if (clipped && _outside(ax, ay, bx, by)) continue;
        if (math.max(ax, bx) < x - far || math.min(ax, bx) > x + far) continue;
        final dx = bx - ax, dy = by - ay;
        final u = (((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)).clamp(0.0, 1.0);
        final ex = ax + dx * u - x, ey = ay + dy * u - y;
        best = math.min(best, ex * ex + ey * ey);
      }
    }
    return math.sqrt(best) * m * (wet ? 1 : -1);
  }
}

/// The built-in map (assets/review/ground.json). Null outside it.
Shore builtInShore(String ground) {
  final g = (jsonDecode(ground) as Map)['inlet'] as Map;
  final box = [for (final v in g['box'] as List) (v as num).toDouble()];
  final ox = (g['ox'] as num).toDouble(), oy = (g['oy'] as num).toDouble(), k = (g['k'] as num).toDouble();
  final rings = [
    for (final ring in (g['water'] as String).split('Z'))
      if (ring.trim().isNotEmpty)
        [for (final v in RegExp(r'-?[\d.]+').allMatches(ring)) double.parse(v.group(0)!)]
  ];
  final size = math.max((_mercX(box[2]) - _mercX(box[0])) * k, (_mercY(box[1]) - _mercY(box[3])) * k);
  final water = WaterShapes(size, [rings]);
  return (lat, lon) {
    if (lon <= box[0] || lon >= box[2] || lat <= box[1] || lat >= box[3]) return null;
    final m = _world * math.cos(lat * math.pi / 180) / k;
    return water.distance((_mercX(lon) - ox) * k, (_mercY(lat) - oy) * k, m);
  };
}

/// OpenFreeMap's water, from the zoom 14 tiles under a track. Tiles are kept in
/// [read] and [write]'s store, so a trip needs the internet only once.
class ShoreTiles {
  ShoreTiles({required this.read, required this.write, http.Client? client}) : _client = client ?? http.Client();

  final Future<Uint8List?> Function(String name) read;
  final Future<void> Function(String name, Uint8List bytes) write;
  final http.Client _client;

  static const _z = 14, _n = 1 << _z;

  /// A long drive crosses hundreds of tiles. The places it stopped at come
  /// first, then others evenly along the way.
  static const maxTiles = 60;

  /// The water under [places], most needed first, or null if any of it couldn't
  /// be had: better to say nothing until next time than half of it.
  Future<Shore?> under(List<(double, double)> places) async {
    final want = <(int, int)>{};
    for (final (lat, lon) in places) {
      if (want.length >= maxTiles) break;
      want.add(((_mercX(lon) * _n).floor(), (_mercY(lat) * _n).floor()));
    }
    final have = <(int, int), WaterShapes>{};
    final todo = want.toList();
    String? address;
    var failed = false;
    Future<void> work() async {
      while (todo.isNotEmpty) {
        final t = todo.removeAt(0), name = 'water-$_z-${t.$1}-${t.$2}.pbf';
        try {
          var b = await read(name);
          if (b == null) {
            final from = address ??= await _tileAddress();
            final r = await _client
                .get(Uri.parse(from.replaceFirst('{z}', '$_z').replaceFirst('{x}', '${t.$1}').replaceFirst('{y}', '${t.$2}')))
                .timeout(const Duration(seconds: 10));
            if (r.statusCode != 200 && r.statusCode != 204) throw http.ClientException('${r.statusCode}');
            b = r.bodyBytes;
            await write(name, b);
          }
          have[t] = waterIn(b);
        } catch (_) {
          failed = true; // no signal, or not a tile
          todo.clear();
        }
      }
    }

    // One first, so the others know the address.
    if (todo.isNotEmpty) {
      final rest = todo.sublist(1);
      todo.removeRange(1, todo.length);
      await work();
      if (failed) return null;
      todo.addAll(rest);
      await Future.wait([for (var i = 0; i < 6; i++) work()]);
    }
    if (failed || have.isEmpty) return null;
    return (lat, lon) {
      final x = _mercX(lon) * _n, y = _mercY(lat) * _n;
      final w = have[(x.floor(), y.floor())];
      if (w == null) return null;
      return w.distance((x - x.floor()) * w.size, (y - y.floor()) * w.size,
          _world * math.cos(lat * math.pi / 180) / _n / w.size);
    };
  }

  /// The tiles' address has a date in it that changes with each new map.
  Future<String> _tileAddress() async {
    final r = await _client.get(Uri.parse('https://tiles.openfreemap.org/planet')).timeout(const Duration(seconds: 10));
    return ((jsonDecode(r.body) as Map)['tiles'] as List).first as String;
  }
}

/// The water layer's shapes in a vector tile
/// (https://github.com/mapbox/vector-tile-spec/tree/master/2.1).
WaterShapes waterIn(Uint8List tile) {
  final shapes = <List<List<double>>>[];
  var extent = 4096;
  for (final (f, _, layer) in _fields(tile)) {
    if (f != 3 || layer == null) continue;
    final parts = _fields(layer).toList();
    if (!parts.any((p) => p.$1 == 1 && p.$3 != null && utf8.decode(p.$3!) == 'water')) continue;
    for (final (f, v, feature) in parts) {
      if (f == 5) extent = v;
      if (f != 2 || feature == null) continue;
      var polygon = false;
      Uint8List? shape;
      for (final (f, v, b) in _fields(feature)) {
        if (f == 3) polygon = v == 3;
        if (f == 4) shape = b;
      }
      if (polygon && shape != null) shapes.add(_rings(shape));
    }
  }
  return WaterShapes(extent.toDouble(), shapes, clipped: true);
}

List<List<double>> _rings(Uint8List b) {
  final out = <List<double>>[];
  final r = _Reader(b);
  var x = 0, y = 0;
  int zig(int v) => v.isEven ? v >> 1 : -((v + 1) >> 1);
  while (!r.done) {
    final c = r.varint(), op = c & 7;
    if (op == 7) continue; // close
    for (var n = c >> 3; n > 0; n--) {
      x += zig(r.varint());
      y += zig(r.varint());
      if (op == 1) out.add([]);
      out.last.addAll([x.toDouble(), y.toDouble()]);
    }
  }
  return out;
}

/// A protobuf message's fields: number, value, and bytes for those that have them.
Iterable<(int, int, Uint8List?)> _fields(Uint8List b) sync* {
  final r = _Reader(b);
  while (!r.done) {
    final k = r.varint();
    switch (k & 7) {
      case 0:
        yield (k >> 3, r.varint(), null);
      case 1:
        r.bytes(8);
      case 2:
        yield (k >> 3, 0, r.bytes(r.varint()));
      case 5:
        r.bytes(4);
      default:
        throw const FormatException('not a vector tile');
    }
  }
}

class _Reader {
  _Reader(this._b);
  final Uint8List _b;
  int _i = 0;
  bool get done => _i >= _b.length;
  int varint() {
    var v = 0, s = 0;
    while (true) {
      final c = _b[_i++];
      v |= (c & 0x7f) << s;
      if (c < 0x80) return v;
      s += 7;
    }
  }

  Uint8List bytes(int n) {
    final r = Uint8List.sublistView(_b, _i, _i + n);
    _i += n;
    return r;
  }
}
