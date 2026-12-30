import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:catch_log/core/drifts.dart';
import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/shore.dart';
import 'package:catch_log/core/ways.dart';
import 'package:catch_log/ui/vehicles.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _lat = -34.0, _lon = 151.0;
final _mLon = 111320 * math.cos(_lat * math.pi / 180);

/// Made-up water: everything east of the line x = 0, in metres.
double? _shore(double lat, double lon) => ((lon - _lon) * _mLon).clamp(-shoreFarM, shoreFarM);

/// A track made a leg at a time, in metres, with the wobble a GPS has.
class _Walkthrough {
  _Walkthrough(this.x, this.y);
  double x, y;
  final start = DateTime.utc(2026, 1, 3, 20);
  int s = 0;
  final points = <TrackPoint>[];
  final _r = math.Random(4);
  int get t => start.millisecondsSinceEpoch + s * 1000;

  void _put() {
    final wx = x + (_r.nextDouble() - .5) * 2, wy = y + (_r.nextDouble() - .5) * 2;
    points.add(TrackPoint(time: start.add(Duration(seconds: s)), lat: _lat + wy / 111320, lon: _lon + wx / _mLon));
    s += 2;
  }

  void wait(int minutes) {
    for (var i = 0; i < minutes * 30; i++) {
      _put();
    }
  }

  void go(double tx, double ty, double kmh) {
    final d = math.sqrt((tx - x) * (tx - x) + (ty - y) * (ty - y)), n = math.max(1, (d / (kmh / 3.6) / 2).round());
    final x0 = x, y0 = y;
    for (var i = 1; i <= n; i++) {
      x = x0 + (tx - x0) * i / n;
      y = y0 + (ty - y0) * i / n;
      _put();
    }
  }
}

void main() {
  List<By> kinds(List<Way> w) => [for (final x in w) x.by];

  test('a leap in the track on the water does not make the boat a car', () {
    // Jason, 2026-12-30: "the car drives right into the water"
    final w = _Walkthrough(-3000, 0)
      ..wait(2)
      ..go(-60, 0, 55)
      ..wait(5);
    w
      ..go(15, 0, 4)
      ..wait(1)
      ..go(400, 0, 20);
    w.x = 1900; // the GPS was out, and the time it took is lost
    w
      ..go(2300, 0, 20)
      ..wait(30);
    expect(kinds(waysOf(w.points, const [], _shore)), [By.car, By.foot, By.boat]);
  });

  test('a long bridge is still a drive', () {
    final w = _Walkthrough(-3000, 0)
      ..go(-10, 0, 100)
      ..go(9000, 0, 100)
      ..wait(5);
    expect(kinds(waysOf(w.points, const [], _shore)).first, By.car);
  });

  test('drive to the ramp, out in the boat, and home', () {
    final w = _Walkthrough(-3000, 0)
      ..wait(2)
      ..go(-10, 0, 55)
      ..wait(5);
    final launched = w.t;
    w.go(15, 0, 4);
    final aboard = w.t;
    w
      ..wait(4)
      ..go(2000, 500, 35)
      ..go(2050, 900, 1.5)
      ..go(15, 0, 35)
      ..wait(3);
    final landed = w.t;
    w.go(-10, 0, 4);
    final parked = w.t;
    w
      ..wait(10)
      ..go(-3000, 0, 50)
      ..wait(5);
    final l = waysOf(w.points, const [], _shore);
    // "There's almost always a small walk from the car to the boat."
    expect(kinds(l), [By.car, By.foot, By.boat, By.foot, By.car]);
    // it takes until the boat is away to be sure, but the change goes back to where it began
    expect((l[1].t - launched).abs(), lessThan(15000));
    expect((l[2].t - aboard).abs(), lessThan(15000));
    expect((l[3].t - landed).abs(), lessThan(15000));
    expect((l[4].t - parked).abs(), lessThan(15000));
    expect(wayAt(l, launched + 60000), By.boat);
    expect(wayAt(const [], 0), By.boat);
  });

  test('park, walk to the rocks with stops on the way, and fish there', () {
    final w = _Walkthrough(-2000, 0)
      ..wait(1)
      ..go(-90, 0, 50)
      ..wait(2);
    final off = w.t;
    w
      ..go(-60, 0, 4)
      ..wait(1)
      ..go(-30, 0, 4)
      ..wait(1)
      ..go(0, 0, 3)
      ..wait(60)
      ..go(3, 20, 2)
      ..wait(40)
      ..go(-90, 0, 4);
    final back = w.t;
    w
      ..wait(2)
      ..go(-2000, 0, 50);
    final l = waysOf(w.points, const [], _shore);
    expect(kinds(l), [By.car, By.foot, By.car]);
    expect((l[1].t - off).abs(), lessThan(15000));
    expect((l[2].t - back).abs(), lessThan(15000));
  });

  test("a walk along the water's edge, with no boat all day, has no boat and no drifts", () {
    final w = _Walkthrough(-2000, 0)
      ..go(-20, 0, 50)
      ..wait(2)
      ..go(1, 400, 4) // the wobble puts half of it in the water
      ..wait(20)
      ..go(1, 10, 4)
      ..wait(4)
      ..go(-2000, 0, 50);
    final l = waysOf(w.points, const [], _shore);
    expect(kinds(l), [By.car, By.foot, By.car]);
    expect(findDrifts(w.points, const [], ways: l), isEmpty);
  });

  // A GPS standing still wanders for minutes at a time: [m] metres is typical, three times that the worst.
  List<TrackPoint> wandering(List<TrackPoint> p, double m, int seed) {
    final r = math.Random(seed);
    double n() => r.nextDouble() + r.nextDouble() + r.nextDouble() - 1.5;
    var x = 0.0, y = 0.0;
    return [
      for (final q in p)
        () {
          x = x * .985 + n() * m * .35;
          y = y * .985 + n() * m * .35;
          return TrackPoint(time: q.time, lat: q.lat + y / 111320, lon: q.lon + x / _mLon);
        }()
    ];
  }

  test('off the rocks the wander never makes a boat, even where the map has the rocks out in the water', () {
    for (final out in [0.0, 15.0, 30.0, 45.0]) {
      for (var seed = 0; seed < 8; seed++) {
        final w = _Walkthrough(-2000, 0)
          ..go(-120, 0, 50)
          ..wait(3)
          ..go(out, 0, 3.5)
          ..wait(90)
          ..go(-120, 0, 3.5)
          ..wait(3)
          ..go(-2000, 0, 50);
        final l = waysOf(wandering(w.points, 6, seed), const [], _shore);
        expect(kinds(l), [By.car, By.foot, By.car], reason: '$out m out, $seed');
      }
    }
  });

  test('up a narrow river: on foot along the bank, or the boat up the middle', () {
    // 50 m across, running north
    double? river(double lat, double lon) {
      final x = (lon - _lon) * _mLon;
      return math.min(x, 50 - x).clamp(-shoreFarM, shoreFarM);
    }

    for (var seed = 0; seed < 8; seed++) {
      final bank = _Walkthrough(-2, 0)
        ..go(-2, 400, 3.5)
        ..wait(15)
        ..go(-2, 900, 3.5)
        ..wait(15);
      expect(kinds(waysOf(wandering(bank.points, 4, seed), const [], river)), [By.foot], reason: '$seed');
      final boat = _Walkthrough(25, 0)
        ..go(25, 900, 15)
        ..wait(15)
        ..go(25, 1300, 6)
        ..wait(15);
      expect(kinds(waysOf(wandering(boat.points, 2, seed), const [], river)), [By.boat], reason: '$seed');
    }
  });

  test('a stop on the way down to the jetty is still one walk', () {
    final w = _Walkthrough(-3000, 0)
      ..go(-40, 0, 50)
      ..wait(3)
      ..go(-1, 10, 4)
      ..wait(1)
      ..go(18, 20, 3)
      ..wait(5)
      ..go(2000, 0, 35);
    final l = waysOf(w.points, const [], _shore);
    expect(kinds(l), [By.car, By.foot, By.boat]);
    expect(wayAt(l, l[2].t - 5000), By.foot);
  });

  test('the car creeping in the queue at the ramp, backing the trailer in, and parking is all the car', () {
    final w = _Walkthrough(-3000, 0)
      ..go(-200, 0, 50)
      ..wait(3)
      ..go(-160, 0, 5)
      ..wait(3)
      ..go(-120, 0, 5)
      ..wait(3)
      ..go(-20, 0, 15)
      ..wait(1)
      ..go(-6, 0, 3) // backing in
      ..wait(4)
      ..go(-150, 60, 20)
      ..wait(2);
    final off = w.t;
    w
      ..go(15, 0, 4)
      ..wait(3)
      ..go(2000, 0, 35);
    final l = waysOf(w.points, const [], _shore);
    expect(kinds(l), [By.car, By.foot, By.boat]);
    expect((l[1].t - off).abs(), lessThan(15000));
  });

  test('parked, the wander is not a walk', () {
    for (var seed = 0; seed < 20; seed++) {
      final w = _Walkthrough(-2000, 0)
        ..go(-60, 0, 50)
        ..wait(100);
      expect(kinds(waysOf(wandering(w.points, 5, seed), const [], _shore)), [By.car], reason: 'the end, $seed');
      w.go(-2000, 0, 50);
      expect(kinds(waysOf(wandering(w.points, 5, seed), const [], _shore)), [By.car], reason: '$seed');
    }
  });

  test('traffic lights and a bridge are still the car', () {
    final w = _Walkthrough(-1500, 0)
      ..go(-700, 0, 50)
      ..wait(2)
      ..go(-650, 0, 6)
      ..wait(1)
      ..go(200, 0, 60) // over a bridge
      ..go(-1500, 900, 60)
      ..wait(1);
    expect(kinds(waysOf(w.points, const [], _shore)), [By.car]);
  });

  test('the boat close in at the jetty, where the GPS puts it on land, is still the boat', () {
    final w = _Walkthrough(20, 0)
      ..go(900, 0, 30)
      ..wait(10)
      ..go(4, 0, 20)
      ..wait(3)
      ..go(-6, 5, 1)
      ..wait(8)
      ..go(900, 300, 30)
      ..wait(5);
    expect(kinds(waysOf(w.points, const [], _shore)), [By.boat]);
  });

  test('a session on the rocks only is on foot', () {
    final w = _Walkthrough(-2, 0)
      ..wait(60)
      ..go(8, 10, 2)
      ..wait(60);
    expect(kinds(waysOf(w.points, [w.start.millisecondsSinceEpoch + 600000], _shore)), [By.foot]);
  });

  test('on a parked spot with a fish, somebody got out', () {
    final w = _Walkthrough(-2000, 0)
      ..go(-10, 0, 50)
      ..wait(1);
    final fish = w.t + 60000;
    w
      ..wait(30)
      ..go(-2000, 0, 50);
    expect(kinds(waysOf(w.points, [fish], _shore)), [By.car, By.foot, By.car]);
    expect(kinds(waysOf(w.points, const [], _shore)), [By.car]);
  });

  test('where the water is not known, nothing is said', () {
    final w = _Walkthrough(-100, 0)..go(900, 0, 30);
    expect(waysOf(w.points, const [], null), isEmpty);
    expect(waysOf(w.points, const [], (_, _) => null), isEmpty);
  });

  test('the replay slows down for a short walk, and not for a long one', () {
    const w = [Way(0, By.car), Way(600000, By.foot), Way(660000, By.boat), Way(9000000, By.foot)];
    double at(int t, [int speed = 120]) => replaySpeed(w, t, 10800000, speed);
    expect(at(599999), 120);
    expect(at(600000), 20, reason: 'a minute in 3 s');
    expect(at(659999), 20);
    expect(at(660000), 120);
    expect(at(9500000), 120, reason: 'half an hour on the bank');
    expect(at(630000, 10), 10, reason: 'never faster');
    expect(replaySpeed(const [], 5, 10, 60), 60);
  });

  test('faces the way it goes, and stays put when parked', () {
    final w = _Walkthrough(0, 0)
      ..go(500, 0, 40)
      ..go(500, 500, 40)
      ..wait(5);
    double at(int s, [double last = 9]) => headingAt(w.points, w.start.millisecondsSinceEpoch + s * 1000, drifting: false, last: last);
    expect(at(20), closeTo(0, .1));
    expect(at(70), closeTo(-math.pi / 2, .1), reason: 'north is up the screen');
    expect(at(300, .7), .7);
  });

  group('water from the map tiles', () {
    // One tile, its water a lake with an island, and a pond on its own.
    List<int> vi(int v) {
      final o = <int>[];
      while (v >= 0x80) {
        o.add((v & 0x7f) | 0x80);
        v >>= 7;
      }
      return o..add(v);
    }

    List<int> field(int n, List<int> b) => [...vi(n << 3 | 2), ...vi(b.length), ...b];
    int zig(int v) => v >= 0 ? v * 2 : -v * 2 - 1;
    List<int> shape(List<List<(int, int)>> rings) {
      final o = <int>[];
      var x = 0, y = 0;
      for (final r in rings) {
        for (final (i, (px, py)) in r.indexed) {
          if (i == 0) o.addAll(vi(1 << 3 | 1));
          if (i == 1) o.addAll(vi((r.length - 1) << 3 | 2));
          o
            ..addAll(vi(zig(px - x)))
            ..addAll(vi(zig(py - y)));
          (x, y) = (px, py);
        }
        o.addAll(vi(1 << 3 | 7));
      }
      return [...vi(3 << 3), 3, ...field(4, o)];
    }

    List<(int, int)> box(int a, int b, int c, int d) => [(a, b), (c, b), (c, d), (a, d)];
    final tile = Uint8List.fromList([
      ...field(3, [...field(1, utf8.encode('landuse')), ...field(2, shape([box(0, 0, 4096, 4096)]))]),
      ...field(3, [
        ...vi(15 << 3), 2, // version
        ...field(1, utf8.encode('water')),
        ...field(2, shape([box(-64, -64, 2000, 4160), box(500, 500, 1000, 1000)])),
        ...field(2, shape([box(3000, 3000, 3200, 3200)])),
        ...vi(5 << 3), ...vi(4096),
      ]),
    ]);

    test('which side of the edge, and how far', () {
      final w = waterIn(tile);
      expect(w.distance(1500, 2000, .1), closeTo(50, .01));
      expect(w.distance(2100, 2000, .1), closeTo(-10, .01));
      expect(w.distance(750, 600, .1), closeTo(-10, .01), reason: 'the island');
      expect(w.distance(3100, 3150, .1), closeTo(5, .01), reason: 'the pond');
      expect(w.distance(100, 2000, .1), shoreFarM, reason: "the tile's own edge isn't a shore");
    });

    test('kept for next time, and no signal is no answer', () async {
      final kept = <String, Uint8List>{};
      var asked = 0;
      ShoreTiles tiles(bool signal) => ShoreTiles(
          read: (n) async => kept[n],
          write: (n, b) async => kept[n] = b,
          client: MockClient((r) async {
            asked++;
            if (!signal) throw http.ClientException('no signal');
            if (r.url.path == '/planet') return http.Response('{"tiles":["https://t.example/{z}/{x}/{y}.pbf"]}', 200);
            return http.Response.bytes(tile, 200);
          }));
      expect(await tiles(false).under([(_lat, _lon)]), isNull);
      asked = 0;
      final s = await tiles(true).under([(_lat, _lon), (_lat, _lon + .0001)]);
      expect(s!(_lat, _lon), isNotNull);
      expect(s(_lat + 1, _lon), isNull);
      expect(asked, 2);
      asked = 0;
      expect((await tiles(false).under([(_lat, _lon)]))!(_lat, _lon), s(_lat, _lon));
      expect(asked, 0);
    });
  });
}
