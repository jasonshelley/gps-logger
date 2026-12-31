import 'dart:math' as math;

import 'package:catch_log/core/drifts.dart';
import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/replay_camera.dart';
import 'package:catch_log/core/trips.dart';
import 'package:catch_log/core/ways.dart';
import 'package:catch_log/data/repository.dart';
import 'package:catch_log/ui/replay_track.dart';
import 'package:flutter_test/flutter_test.dart';

const _lat = -34.0, _lon = 151.0;
final _mLon = 111320 * math.cos(_lat * math.pi / 180);

class _Track {
  final points = <TrackPoint>[];
  double x = 0, y = 0;
  int s = 0;
  int get t => DateTime.utc(2026).millisecondsSinceEpoch + s * 1000;
  void _put() {
    points.add(TrackPoint(time: DateTime.utc(2026).add(Duration(seconds: s)), lat: _lat + y / 111320, lon: _lon + x / _mLon));
    s += 5;
  }

  void wait(double minutes) {
    for (var i = 0; i < minutes * 12; i++) {
      _put();
    }
  }

  void go(double dx, double dy, double kmh) {
    final n = math.max(1, (math.sqrt(dx * dx + dy * dy) / (kmh / 3.6) / 5).round());
    for (var i = 0; i < n; i++) {
      x += dx / n;
      y += dy / n;
      _put();
    }
  }
}

const _w = 360.0, _h = 780.0;
const ReplayRoom _right = (left: 108, top: 110, right: 320, bottom: 428), _under = (left: 40, top: 220, right: 320, bottom: 428);

List<ReplayView> _views(_Track k, List<Drift> ds, int speed, {List<Way> ways = const []}) =>
    replayViews(k.points, ds, speed, ways: ways, w: _w, h: _h, rooms: const [_right, _under]);

/// Metres of ground to a px.
double _mPerPx(ReplayCamera c) => 40075016 * math.cos(_lat * math.pi / 180) / c.k;

/// Where the boat is on the screen.
(double, double) _on(ReplayCamera c, _Track k, int t) {
  final p = positionAt(k.points, t)!;
  return ((mercatorX(p.$2) - c.x) * c.k + _w / 2, (mercatorY(p.$1) - c.y) * c.k + _h / 2);
}

void main() {
  // Jason, 2027-01-01: "I think the fixed zoom works"
  final k = _Track()..go(6000, 0, 60); // the drive
  k.wait(2);
  final walk = k.t;
  k.go(60, 0, 4);
  final jetty = k.t;
  k
    ..wait(2)
    ..go(1000, 0, 9)
    ..go(5000, 1000, 35);
  final ds = <Drift>[];
  for (var i = 0; i < 3; i++) {
    final i0 = k.points.length;
    k.go(300, 0, 1.5);
    final i1 = k.points.length - 1;
    ds.add(Drift(i0, i1, k.points[i0].t, k.points[i1].t));
    k.go(-300, 40, 12);
  }
  k.go(-6000, 0, 35);
  final ways = [Way(k.points.first.t, By.car), Way(walk, By.foot), Way(jetty, By.boat)];

  test('a few still pictures, never cut within a drift, with the boat in all of them', () {
    for (final speed in [30, 60, 120, 300, 600]) {
      final v = _views(k, ds, speed, ways: ways);
      expect(v.first.t, k.points.first.t);
      expect(v.length, inInclusiveRange(speed < 300 ? 2 : 1, 7), reason: '$speed');
      for (final x in v.skip(1)) {
        // to a tenth of a second on screen
        expect(ds.where((d) => x.t > d.startMs + 110 * speed && x.t < d.endMs), isEmpty, reason: '$speed');
      }
      for (var i = 0; i < v.length; i++) {
        final to = i + 1 < v.length ? v[i + 1].t : k.points.last.t;
        for (var t = v[i].t; t < to; t += 1000) {
          final (x, y) = _on(v[i].camera, k, t);
          expect(x, inInclusiveRange(38, 322), reason: '$speed, picture $i');
          expect(y, inInclusiveRange(108, 430), reason: '$speed, picture $i');
          expect(x > 82 || y > 194, isTrue, reason: 'under the small map');
        }
      }
    }
  });

  test('drifts next to each other share a picture, and a walk gets a close one', () {
    final v = _views(k, ds, 60, ways: ways);
    ReplayView at(int t) => v.lastWhere((x) => x.t <= t);
    expect(at(ds[0].endMs - 1000), at(ds[2].endMs - 1000));
    expect(_mPerPx(at(ds[1].startMs).camera) * 318, lessThan(900));
    expect(_mPerPx(at((walk + jetty) ~/ 2).camera) * 318, lessThan(180));
  });

  test('at a cut the boat stays near where it was on the screen', () {
    for (final speed in [60, 120]) {
      final v = _views(k, ds, speed, ways: ways);
      for (var i = 1; i < v.length; i++) {
        final (ax, ay) = _on(v[i - 1].camera, k, v[i].t);
        final (bx, by) = _on(v[i].camera, k, v[i].t);
        expect(math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by)), lessThan(160), reason: '$speed, cut $i');
      }
    }
  });

  test('no track or no time gives no pictures', () {
    expect(replayViews(const [], const [], 60, w: _w, h: _h, rooms: const [_under]), isEmpty);
    expect(replayViews([k.points.first, k.points.first], const [], 60, w: _w, h: _h, rooms: const [_under]), isEmpty);
  });

  test('marks are smaller the wider the view, the same drawn over the map and on it', () {
    expect(markSize(2.2), 1);
    expect(markSize(1), closeTo(.7, .001));
    expect(markSize(.1), kLeastMark);
    // the map's own layers go by zoom
    final l = markPx(10, _lat), z0 = l[3] as double, z1 = l[5] as double;
    double pxPerM(double z) => 512 * math.pow(2, z) / (40075016 * math.cos(_lat * math.pi / 180));
    expect(markSize(pxPerM(z0)) * 10, closeTo(l[4] as double, .001));
    expect(markSize(pxPerM(z1)) * 10, closeTo(l[6] as double, .001));
    final mid = (z0 + z1) / 2, f = (math.pow(math.sqrt2, mid - z0) - 1) / (math.pow(math.sqrt2, z1 - z0) - 1);
    expect(markSize(pxPerM(mid)) * 10, closeTo((l[4] as double) + ((l[6] as double) - (l[4] as double)) * f, .001));
  });

  test('the boat lies side on to a drift and sways a little', () {
    // Jason, 2026-12-30: "We generally drift side on rather than front on, and the boat tends to wiggle around"
    final k = _Track()..go(0, 1500, 30); // north
    final a = k.points.length;
    k.go(400, 0, 1.5); // drifting east
    final b = k.points.length - 1;
    k.go(0, 1500, 30);
    final p = k.points;
    final t = ReplayTrack(TripData(Trip(1, computeTripStats(p, const [])), p, const []), [Drift(a, b, p[a].t, p[b].t)], const [])
      ..speed = 60;
    final seen = <double>[];
    var last = t.heading(p.first.t);
    for (var ms = p.first.t; ms <= p.last.t; ms += 1000) { // 60 frames a second
      final h = t.heading(ms), step = math.atan2(math.sin(h - last), math.cos(h - last));
      expect(step.abs(), lessThan(.1), reason: 'turns smoothly');
      last = h;
      if (ms > p[a].t + 180000 && ms < p[b].t) seen.add(h);
      if (ms > p[b].t + 120000) expect(math.cos(h + math.pi / 2), greaterThan(.98), reason: 'under way it points ahead');
    }
    // north is up the screen and east to the right: broadside to an easterly drift is still facing north
    for (final h in seen) {
      expect(math.atan2(math.sin(h + math.pi / 2), math.cos(h + math.pi / 2)).abs(), lessThan(.2));
    }
    expect(seen.reduce(math.max) - seen.reduce(math.min), greaterThan(.1), reason: 'it wiggles');
    // stopped, it stays as it is
    expect(t.heading(p[b].t - 60000), t.heading(p[b].t - 60000));
  });

  test('a drift is the colour of whoever is ahead on it, grey with no fish, orange for a tie', () {
    final k = _Track()..go(3000, 0, 1.5);
    final p = k.points, n = p.length ~/ 3;
    final ds = [for (var i = 0; i < 3; i++) Drift(i * n, i * n + n - 60, p[i * n].t, p[i * n + n - 60].t)];
    int at(int d, int minutes) => ds[d].startMs + minutes * 60000;
    CatchEvent c(String who, int t) =>
        CatchEvent(angler: who, time: DateTime.fromMillisecondsSinceEpoch(t, isUtc: true), lat: _lat, lon: _lon);
    final fish = [c('Matt', at(0, 2)), c('Jase', at(0, 5)), c('Jase', at(0, 9)), c('Matt', at(1, 3)), c('Jase', ds[1].endMs + 30000)];
    final t = ReplayTrack(
        TripData(Trip(1, computeTripStats(p, fish)), p, [for (final (i, e) in fish.indexed) StoredCatch(i + 1, e)]), ds, const []);
    final jase = driftColor('Jase'), matt = driftColor('Matt');
    expect(t.driftColors(at(0, 1)), [kDriftNone, kDriftNone, kDriftNone]);
    expect(t.driftColors(at(0, 3)), [matt, kDriftNone, kDriftNone]);
    expect(t.driftColors(at(0, 6)), [kDriftTie, kDriftNone, kDriftNone]);
    expect(t.driftColors(at(1, 4)), [jase, matt, kDriftNone]);
    // a press just after the drift still counts for it
    expect(t.driftColors(), [jase, kDriftTie, kDriftNone]);
    expect(t.driftColors(at(0, 6)), [kDriftTie, kDriftNone, kDriftNone], reason: 'moved back by hand');
  });
}
