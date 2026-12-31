import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:catch_log/core/geo.dart';
import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/replay_camera.dart';
import 'package:catch_log/core/trips.dart';
import 'package:catch_log/core/ways.dart';
import 'package:catch_log/data/repository.dart';
import 'package:catch_log/ui/trip_map.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

/// A stand-in for the real map: draws a grid where its camera is, and notes
/// what it was asked to do.
class _FakeMap extends MapLibrePlatform {
  _FakeMap(this.n);
  final int n;
  final calls = <String>[];
  final props = <String, Map<String, dynamic>>{};
  final sources = <String, Map<String, dynamic>>{};
  final hidden = <String>{};
  final camera = ValueNotifier(const CameraPosition(target: LatLng(0, 0)));
  static final all = <_FakeMap>[];

  @override
  Widget buildView(Map<String, dynamic> params, OnPlatformViewCreatedCallback created,
          Set<Factory<OneSequenceGestureRecognizer>>? gestures) =>
      _FakeView(this, () {
        style = params['styleString'] as String?;
        created(n);
      });

  @override
  Future<void> initPlatform(int id) async {
    Future<void>.delayed(const Duration(milliseconds: 50), () => onMapStyleLoadedPlatform(null));
  }

  String? style;
  Duration idleAfter = const Duration(milliseconds: 100);

  void _idleSoon() => Future<void>.delayed(idleAfter, () => onMapIdlePlatform(null));

  @override
  Future<bool?> moveCamera(CameraUpdate u) async {
    calls.add('move');
    final j = u.toJson() as List;
    if (j.first == 'newCameraPosition') camera.value = CameraPosition.fromMap(j[1])!;
    if (j.first == 'newLatLngBounds') _fit(j);
    _idleSoon();
    return true;
  }

  void _fit(List<dynamic> j) {
    final b = j[1] as List;
    final sw = b[0] as List, ne = b[1] as List;
    final c = ReplayCamera.fit(GeoBounds(sw[0] as double, sw[1] as double, ne[0] as double, ne[1] as double), 360, 780,
        left: j[2] as double, top: j[3] as double, right: j[4] as double, bottom: j[5] as double);
    camera.value = CameraPosition(target: LatLng(c.lat, c.lon), zoom: c.zoom);
  }

  @override
  Future<bool?> animateCamera(CameraUpdate u, {Duration? duration}) async {
    calls.add('animate');
    _fit(u.toJson() as List);
    return true;
  }

  @override
  Future<CameraPosition?> queryCameraPosition() async => camera.value;
  @override
  Future<void> setLayerProperties(String id, Map<String, dynamic> p) async {
    calls.add('properties');
    props[id] = p;
  }

  @override
  Future<List<String>> setLayersVisibility(List<String> ids, bool visible) async {
    calls.add('visibility');
    visible ? hidden.removeAll(ids) : hidden.addAll(ids);
    _idleSoon();
    return const [];
  }

  @override
  Future<void> setFilter(String id, dynamic f) async => calls.add('filter');
  @override
  Future<bool> setLayerFilter(String id, String f) async {
    calls.add('filter');
    return true;
  }

  @override
  Future<void> setGeoJsonSource(String id, Map<String, dynamic> g) async {
    calls.add('source');
    sources[id] = g;
  }

  @override
  Future<void> addGeoJsonSource(String id, Map<String, dynamic> g, {String? promoteId}) async => sources[id] = g;
  @override
  void dispose() {
    super.dispose();
    all.remove(this);
  }

  @override
  dynamic noSuchMethod(Invocation i) => Future<void>.value();
}

class _FakeView extends StatefulWidget {
  const _FakeView(this.map, this.created);
  final _FakeMap map;
  final VoidCallback created;
  @override
  State<_FakeView> createState() => _FakeViewState();
}

class _FakeViewState extends State<_FakeView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.created());
  }

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _Grid(widget.map), child: const SizedBox.expand());
}

class _Grid extends CustomPainter {
  _Grid(this.map) : super(repaint: map.camera);
  final _FakeMap map;
  @override
  void paint(Canvas canvas, Size size) {
    final p = map.camera.value, c = ReplayCamera.of(p.target.latitude, p.target.longitude, p.zoom);
    canvas.clipRect(Offset.zero & size);
    canvas.drawColor(map.n.isEven ? const Color(0xFFB7D7F5) : const Color(0xFFCDE8C8), BlendMode.src);
    // lines of the grid are a round number of world steps, so both maps' grids agree
    final step = math.pow(2, -(math.log(c.k / 90) / math.ln2).floor()).toDouble();
    final line = Paint()
      ..color = const Color(0xFF7A95AE)
      ..strokeWidth = 1;
    for (var x = ((c.x - size.width / 2 / c.k) / step).ceil() * step; x < c.x + size.width / 2 / c.k; x += step) {
      final s = (x - c.x) * c.k + size.width / 2;
      canvas.drawLine(Offset(s, 0), Offset(s, size.height), line);
    }
    for (var y = ((c.y - size.height / 2 / c.k) / step).ceil() * step; y < c.y + size.height / 2 / c.k; y += step) {
      final s = (y - c.y) * c.k + size.height / 2;
      canvas.drawLine(Offset(0, s), Offset(size.width, s), line);
    }
  }

  @override
  bool shouldRepaint(_Grid old) => false;
}

/// The made-up sample trip from the replay page.
TripData _sample() {
  final j = jsonDecode(File('test/fixtures/drifts_sample.json').readAsStringSync()) as Map<String, dynamic>;
  final start = j['start'] as int;
  DateTime at(num s) => DateTime.fromMillisecondsSinceEpoch((start + s.toInt()) * 1000, isUtc: true);
  final raw = [for (final p in j['pts'] as List) TrackPoint(time: at(p[0] as num), lat: (p[1] as num).toDouble(), lon: (p[2] as num).toDouble())];
  final pts = [
    for (var i = 0; i < raw.length; i++)
      TrackPoint(
          time: raw[i].time,
          lat: raw[i].lat,
          lon: raw[i].lon,
          speedKmh: i == 0 ? 0 : haversineM(raw[i - 1].lat, raw[i - 1].lon, raw[i].lat, raw[i].lon) / ((raw[i].t - raw[i - 1].t) / 1000) * 3.6)
  ];
  final catches = [
    for (final (i, c) in (j['catches'] as List).indexed)
      () {
        final p = positionAt(pts, at(c as num).millisecondsSinceEpoch)!;
        return CatchEvent(angler: i.isEven ? 'Matt' : 'Jase', time: at(c), lat: p.$1, lon: p.$2);
      }()
  ];
  final t = Trip(1, computeTripStats(pts, catches));
  return TripData(t, pts, [for (final (i, c) in catches.indexed) StoredCatch(i + 1, c)]);
}

void main() {
  test('a camera fits a box inside its padding', () {
    final b = GeoBounds(-37.8, 149.0, -37.7, 149.2);
    final c = ReplayCamera.fit(b, 360, 780, left: 40, right: 40, top: 110, bottom: 350);
    double sx(double lon) => (mercatorX(lon) - c.x) * c.k + 180;
    double sy(double lat) => (mercatorY(lat) - c.y) * c.k + 390;
    expect(sx(149.0), closeTo(40, .01));
    expect(sx(149.2), closeTo(320, .01));
    expect((sy(-37.7) + sy(-37.8)) / 2, closeTo((110 + 430) / 2, .01));
    final back = ReplayCamera.of(c.lat, c.lon, c.zoom);
    expect(back.x, closeTo(c.x, 1e-9));
    expect(back.y, closeTo(c.y, 1e-9));
    expect(back.k / c.k, closeTo(1, 1e-6));
  });

  test('a zoom keeps one point still, and leaves nothing bare', () {
    final wide = ReplayCamera.of(-37.75, 149.1, 13), close = ReplayCamera.of(-37.752, 149.103, 17);
    final u = (close.x * close.k - wide.x * wide.k) / (close.k - wide.k); // the still point
    for (final f in [.2, .5, .8]) {
      final m = wide.towards(close, f);
      expect((u - m.x) * m.k, closeTo((u - wide.x) * wide.k, .01));
    }
    expect(wide.bareTowards(close, 360, 780), lessThan(.02));
    expect(close.bareTowards(wide, 360, 780), lessThan(.02));
    // a drift five screens away can't be slid to
    final far = ReplayCamera(close.x + 5 * 360 / close.k, close.y, close.k);
    expect(close.bareTowards(far, 360, 780), greaterThan(.5));
  });

  testWidgets('a playing replay leaves the map on screen alone, and holds while it zooms', (tester) async {
    tester.view
      ..physicalSize = const Size(720, 1560)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final old = MapLibrePlatform.createInstance;
    addTearDown(() => MapLibrePlatform.createInstance = old);
    var n = 0;
    MapLibrePlatform.createInstance = () {
      final m = _FakeMap(n++);
      _FakeMap.all.add(m);
      return m;
    };
    final data = _sample(), key = GlobalKey<TripMapState>(), shot = GlobalKey();
    final out = Platform.environment['REPLAY_SHOTS'];
    Future<void> save(String name) async {
      if (out == null) return;
      await tester.runAsync(() async {
        final i = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 1);
        File('$out/$name.png').writeAsBytesSync((await i.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      });
    }

    await tester.pumpWidget(MaterialApp(
        home: RepaintBoundary(key: shot, child: TripMap(key: key, data: data, bottomPadding: 328))));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(_FakeMap.all, hasLength(2));
    final [first, second] = _FakeMap.all;
    final map = key.currentState!;
    const speed = 120;
    final s = data.trip.stats;

    // Paused: the first map's own layers, with nothing left out of the faint
    // dots' properties, which would make them large and grey.
    map.setReplayTime(s.startMs + 60000, speed: speed);
    await tester.pump(const Duration(milliseconds: 100));
    expect(first.props['dots-ghost'], containsPair('circle-radius', 1.75));
    expect(first.props['dots-ghost'], containsPair('circle-color', '#ffffff'));
    expect(first.props['route-ghost'], containsPair('line-width', 3.0));

    // Playing: as the trip screen does it, 60 steps a second.
    var t = s.startMs, moves = 0, was = false, front = 0, held = 0;
    map.setReplayTime(t, speed: speed, playing: true);
    for (var f = 0; f < 60 * 240 && t < s.endMs; f++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (map.moving) {
        held++;
        if (moves < 6 && held % 12 == 0) await save('m$moves-${held.toString().padLeft(3, '0')}');
        expect(held, lessThan(300), reason: 'stuck');
      } else {
        if (was) {
          moves++;
          held = 0;
          front = 1 - front;
          if (moves > 1) {
            for (final m in _FakeMap.all) {
              m.calls.clear();
            }
          }
          await save('v$moves');
        }
        final next = map.nextView(t, speed);
        t += 16 * speed;
        if (next != null && t > next) t = next;
        map.setReplayTime(math.min(t, s.endMs), speed: speed, playing: true);
        while (map.zoomDue(speed)) {
          map.zoom(speed);
          await tester.pump(const Duration(milliseconds: 16));
          expect(held++, lessThan(300), reason: 'stuck');
        }
        if (moves > 1) expect([first, second][front].calls, isEmpty, reason: 'the map on screen was touched');
      }
      was = map.moving;
    }
    expect(moves, greaterThan(3));
    expect(first.hidden, contains('route-line'));

    // Over: the first map has it back, with its layers.
    map.setReplayTime(s.endMs, speed: speed);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await save('end');
    expect(first.hidden, isEmpty);
    expect(map.moving, isFalse);
    // and "Show all" brings back the whole trip
    map.setReplayTime(null);
    await tester.pump(const Duration(milliseconds: 100));
    expect(first.props['dots-ghost'], containsPair('circle-opacity', 0.0));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets("the all-time heat map adds every other trip's fish, once each, and comes off again", (tester) async {
    final old = MapLibrePlatform.createInstance;
    addTearDown(() => MapLibrePlatform.createInstance = old);
    MapLibrePlatform.createInstance = () {
      final m = _FakeMap(0);
      _FakeMap.all.add(m);
      return m;
    };
    final data = _sample(), own = data.catches.length;
    StoredCatch at(int id, double lat) => StoredCatch(id,
        CatchEvent(angler: 'Jase', time: DateTime.utc(2023, 2, 24), lat: lat, lon: data.catches.first.event.lon));
    final all = [...data.catches, for (var i = 0; i < 12; i++) at(1000 + i, data.catches.first.event.lat! + 1)];
    Future<void> show(List<StoredCatch>? allTime) async {
      await tester.pumpWidget(MaterialApp(home: TripMap(data: data, bottomPadding: 328, allTime: allTime)));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await show(null);
    final map = _FakeMap.all.single;
    List<int> times() => [for (final f in map.sources['heat']!['features'] as List) f['properties']['t'] as int];
    expect(times(), hasLength(own));
    await show(all);
    expect(times(), hasLength(own + 12));
    expect(times().where((t) => t == 0), hasLength(12), reason: 'there from the start of a replay');
    expect(map.props['hotspots']!['heatmap-intensity'], closeTo(1 / .3989422804 / 15, 1e-6));
    expect((map.sources['catches']!['features'] as List), hasLength(own), reason: "only this trip's pins");
    await show(null);
    expect(times(), hasLength(own));
    expect(map.props['hotspots']!['heatmap-intensity'], closeTo(1 / .3989422804 / 5, 1e-6));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a walk that is only known once the map is up turns from dots into a line', (tester) async {
    final old = MapLibrePlatform.createInstance;
    addTearDown(() => MapLibrePlatform.createInstance = old);
    _FakeMap.all.clear();
    var n = 0;
    MapLibrePlatform.createInstance = () {
      final m = _FakeMap(n++);
      _FakeMap.all.add(m);
      return m;
    };
    final data = _sample(), p = data.track;
    Future<void> show(List<Way> ways) async {
      await tester.pumpWidget(MaterialApp(home: TripMap(data: data, bottomPadding: 0, ways: ways)));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    List<Map> features(String id) => [for (final f in _FakeMap.all.first.sources[id]!['features'] as List) f as Map];
    bool walk(Map f) => (f['properties'] as Map)['d'] == -2;
    int early(Iterable<Map> l) => l.where((f) => ((f['properties'] as Map)['t'] as int) < p[40].t).length;
    await show(const []);
    expect(features('route').where(walk), isEmpty);
    expect(early(features('dots')), greaterThan(0));
    await show([Way(p.first.t, By.foot), Way(p[40].t, By.boat)]);
    expect(features('route').where(walk), isNotEmpty);
    expect(early(features('dots')), 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('both maps are satellite pictures, and a slow view holds the boat only until it has loaded', (tester) async {
    tester.view
      ..physicalSize = const Size(720, 1560)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final old = MapLibrePlatform.createInstance;
    addTearDown(() => MapLibrePlatform.createInstance = old);
    var n = 0;
    MapLibrePlatform.createInstance = () {
      final m = _FakeMap(n++);
      _FakeMap.all.add(m);
      return m;
    };
    final data = _sample(), key = GlobalKey<TripMapState>();
    await tester.pumpWidget(MaterialApp(home: TripMap(key: key, data: data, bottomPadding: 328)));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final [first, second] = _FakeMap.all;
    expect(second.calls.where((c) => c == 'move').length, greaterThan(3), reason: 'saw the views ahead of time');
    expect(first.style, contains('raster'));
    expect(second.style, contains('raster'));
    expect(find.textContaining('EOX'), findsOneWidget);
    final map = key.currentState!, s = data.trip.stats;
    map.setReplayTime(s.startMs + 600000);
    await tester.pump(const Duration(seconds: 2));
    expect(first.props['dots-ghost'], containsPair('circle-color', '#ffffff'));

    // Playing with a slow signal: a view that's late holds the boat, 2.5 s at
    // most and then the zoom, and it never goes on without its view.
    first.idleAfter = second.idleAfter = const Duration(milliseconds: 2000);
    var t = s.startMs + 600000, held = 0, most = 0, waits = 0;
    for (var f = 0; f < 60 * 40; f++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (map.moving) {
        most = math.max(most, ++held);
        continue;
      }
      held = 0;
      if (map.zoomDue(120)) {
        expect(++waits * 16, lessThan(2600));
        map.zoom(120);
        continue;
      }
      waits = 0;
      t += 16 * 120;
      map.setReplayTime(math.min(t, s.endMs), speed: 120, playing: true);
    }
    expect(most * 16, inInclusiveRange(1100, 1400));
    expect(first.hidden, contains('route-line'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
