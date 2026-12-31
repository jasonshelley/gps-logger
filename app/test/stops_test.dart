import 'dart:math' as math;

import 'package:catch_log/core/drifts.dart';
import 'package:catch_log/core/geo.dart';
import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/replay_link.dart';
import 'package:catch_log/core/stops.dart';
import 'package:catch_log/core/ways.dart';
import 'package:flutter_test/flutter_test.dart';

const _lat = -34.0, _lon = 151.0;
final _mLon = 111320 * math.cos(_lat * math.pi / 180);

/// A fix a second, with the slow wander a still GPS has: about [wander] m each
/// way, taking half a minute or so to change its mind.
class _Trip {
  double x = 0, y = 0, ex = 0, ey = 0, wander = 3;
  int s = 0;
  final points = <TrackPoint>[];
  final _r = math.Random(3);
  double _g() => math.sqrt(-2 * math.log(1 - _r.nextDouble())) * math.cos(2 * math.pi * _r.nextDouble());
  int get t => DateTime.utc(2026, 1, 3).millisecondsSinceEpoch + s * 1000;

  void _put() {
    const keep = 29 / 30;
    final step = wander * math.sqrt(1 - keep * keep);
    ex = ex * keep + _g() * step;
    ey = ey * keep + _g() * step;
    points.add(TrackPoint(
        time: DateTime.fromMillisecondsSinceEpoch(t, isUtc: true),
        lat: _lat + (y + ey) / 111320,
        lon: _lon + (x + ex) / _mLon,
        speedKmh: 1));
    s++;
  }

  void wait(int seconds) {
    for (var i = 0; i < seconds; i++) {
      _put();
    }
  }

  void go(double tx, double ty, double kmh) {
    final x0 = x, y0 = y, n = (math.sqrt((tx - x) * (tx - x) + (ty - y) * (ty - y)) / (kmh / 3.6)).round();
    for (var i = 1; i <= n; i++) {
      x = x0 + (tx - x0) * i / n;
      y = y0 + (ty - y0) * i / n;
      _put();
    }
  }
}

double _length(List<TrackPoint> p, int fromMs, int toMs) {
  final q = [for (final k in p) if (k.t >= fromMs && k.t < toMs) k];
  var m = 0.0;
  for (var i = 1; i < q.length; i++) {
    m += haversineM(q[i - 1].lat, q[i - 1].lon, q[i].lat, q[i].lon);
  }
  return m;
}

double _fromM(TrackPoint p, double x, double y) => haversineM(p.lat, p.lon, _lat + y / 111320, _lon + x / _mLon);

void main() {
  test('the car and the boat stand still where they stop', () {
    final w = _Trip()..go(1500, 0, 50);
    final parked = w.t;
    w.wait(600);
    final foot = w.t;
    w
      ..go(1560, 0, 4)
      ..wait(120);
    final boat = w.t;
    w.wait(480);
    final off = w.t;
    w.go(1560, 900, 20);
    final ways = [Way(w.points.first.t, By.car), Way(foot, By.foot), Way(boat, By.boat)];
    final q = settle(w.points, ways, const []);
    expect(q.length, w.points.length);
    expect([for (final p in q) p.t], [for (final p in w.points) p.t]);
    for (final (a, b) in [(parked, foot), (boat, off)]) {
      expect(_length(w.points, a, b), greaterThan(150));
      expect(_length(q, a + 10000, b - 10000), lessThan(12));
    }
    // each in its own place, and the walk between them all there
    expect(_fromM(q[w.points.indexWhere((p) => p.t == parked) + 300], 1500, 0), lessThan(4));
    expect(_fromM(q[w.points.indexWhere((p) => p.t == boat) + 240], 1560, 0), lessThan(4));
    expect(haversineM(q[w.points.indexWhere((p) => p.t == foot) - 30].lat, q[w.points.indexWhere((p) => p.t == foot) - 30].lon,
        q[w.points.indexWhere((p) => p.t == boat)].lat, q[w.points.indexWhere((p) => p.t == boat)].lon), inInclusiveRange(50, 70));
  });

  test('parked under a roof, wandering 50 m and back, is one place', () {
    final w = _Trip()
      ..wander = 5
      ..go(1500, 0, 50)
      ..wait(1200)
      ..go(1552, 0, 6)
      ..go(1500, 0, 6)
      ..wait(1200);
    final q = settle(w.points, [Way(w.points.first.t, By.car)], const []);
    expect({for (final p in q.skip(200)) (p.lat, p.lon)}.length, 1);
  });

  test('on foot the jitter goes and where they were stays', () {
    // Jason, 2026-12-31: "With noise, I could see which side of the rocks I was on."
    for (final every in [1, 6]) {
      final w = _Trip()..wander = .5;
      final r = math.Random(5);
      w
        ..go(60, 0, 4)
        ..wait(300)
        ..go(60, 8, 2) // round to the other side
        ..wait(300)
        ..go(0, 8, 4);
      final p = [
        for (final (i, q) in w.points.indexed)
          if (i % every == 0)
            TrackPoint(time: q.time, lat: q.lat + (r.nextDouble() - .5) * 4 / 111320, lon: q.lon + (r.nextDouble() - .5) * 4 / _mLon, hdop: 1.1)
      ];
      final q = settle(p, [Way(p.first.t, By.foot)], const []);
      expect([for (final k in q) k.t], [for (final k in p) k.t]);
      TrackPoint at(int s) => q.lastWhere((k) => k.t <= p.first.t + s * 1000);
      for (final (s, x, y) in [(30, 33.0, 0.0), (150, 60.0, 0.0), (300, 60.0, 0.0), (420, 60.0, 8.0), (600, 60.0, 8.0)]) {
        expect(_fromM(at(s), x, y), lessThan(2.5), reason: 'after $s s, a fix every $every s');
      }
      final a = p.first.t + 80000, b = p.first.t + 340000;
      expect(_length(q, a, b), lessThan(_length(p, a, b) * (every == 1 ? .15 : .4)));
      expect(_length(q, a, b), greaterThan(3), reason: 'they were not nailed down');
    }
  });

  test('a slow walk is all there, and everything under way stays as logged', () {
    final w = _Trip()..go(400, 0, 2.5);
    final foot = w.points.length;
    w.go(400, 3000, 30);
    final all = settle(w.points, [Way(w.points.first.t, By.foot), Way(w.points[foot].t, By.car)], const []);
    expect(_length(all.sublist(0, foot), 0, 1 << 60), inInclusiveRange(380, 450));
    final q = all.sublist(foot);
    w.points.removeRange(0, foot);
    expect([for (var i = 0; i < q.length; i++) identical(q[i], w.points[i])], everyElement(isTrue));
  });

  test('a slow drift is never a stop, whether it is known to be a drift or not', () {
    final w = _Trip()
      ..wander = 1
      ..go(900, 0, 20);
    final a = w.points.length;
    w.go(900, 300, 0.6);
    final b = w.points.length - 1;
    w.go(1800, 300, 20);
    for (final drifts in [<Drift>[], [Drift(a, b, w.points[a].t, w.points[b].t)]]) {
      final q = settle(w.points, const [], drifts);
      expect([for (var i = 0; i < q.length; i++) identical(q[i], w.points[i])], everyElement(isTrue));
    }
  });

  test('a replay link has the stops without the wander', () {
    final w = _Trip()
      ..wander = 6
      ..go(1500, 0, 50)
      ..wait(1800);
    final ways = [Way(w.points.first.t, By.car)];
    final link = replayLinkWithin(points: w.points, catches: const [], anglers: const ['Jase'], maxLength: 100000, ways: ways);
    final s = decodeReplay(link.split('#').last);
    expect({for (final p in s.points.where((p) => p.time.isAfter(w.points[200].time))) (p.lat, p.lon)}.length, 1);
  });

  test('nothing to do for no points', () {
    expect(settle(const [], const [], const []), isEmpty);
  });
}
