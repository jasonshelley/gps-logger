import 'dart:math' as math;

import 'package:catch_log/core/drifts.dart';
import 'package:catch_log/core/geo.dart';
import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/replay_camera.dart';
import 'package:catch_log/core/ways.dart';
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

double _across(GeoBounds b) => (b.maxLat - b.minLat) * 111320;

void main() {
  test('the slower they go, the closer it is, with the ramp as one view', () {
    final k = _Track()
      ..go(6000, 0, 60); // the drive
    final parked = k.t;
    k.wait(4);
    final walk = k.t;
    k.go(60, 0, 4);
    final jetty = k.t;
    k.wait(6);
    final leaves = k.t;
    k.go(1000, 0, 9); // slowly up the channel
    final open = k.t;
    k.go(6000, 0, 35);
    final i0 = k.points.length;
    k.go(300, 0, 1.5);
    final i1 = k.points.length - 1;
    final ds = [Drift(i0, i1, k.points[i0].t, k.points[i1].t)];
    k.go(-6000, 0, 35);
    final ways = [Way(k.points.first.t, By.car), Way(walk, By.foot), Way(jetty, By.boat)];
    final v = replayViews(k.points, ds, 60, ways: ways);
    expect(v.length, 6, reason: 'drive, ramp, channel, open water, drift, home');
    final starts = [k.points.first.t, parked, leaves, open, ds.single.startMs, ds.single.endMs];
    for (var i = 0; i < 6; i++) {
      expect((v[i].t - starts[i]).abs(), lessThan(25000), reason: '$i');
    }
    final size = [for (final x in v) _across(x.box)];
    expect(size[1], lessThan(300));
    expect(size[2], inInclusiveRange(470, 700));
    expect(size[0], greaterThan(1100));
    expect(size[3], greaterThan(1100));
    expect(size[4], lessThan(300));
  });

  test('a walk gets its close view at any speed, and short stops never bounce the camera', () {
    final k = _Track()
      ..go(3000, 0, 50)
      ..wait(1);
    final walk = k.t;
    k.go(60, 0, 4);
    final away = k.t;
    k
      ..wait(1)
      ..go(1500, 0, 30)
      ..wait(.5)
      ..go(1500, 0, 30)
      ..wait(.5)
      ..go(3000, 0, 30);
    final ways = [Way(k.points.first.t, By.car), Way(walk, By.foot), Way(away, By.boat)];
    for (final speed in [60, 300, 1200]) {
      final v = replayViews(k.points, const [], speed, ways: ways);
      expect(v.length, 3, reason: '$speed');
      expect(_across(v[1].box), lessThan(300));
      expect(v[1].t, lessThanOrEqualTo(walk));
    }
    // and with nowhere known to have been walked, it's too short to stop for
    expect(replayViews(k.points, const [], 300).length, 1);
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
}
