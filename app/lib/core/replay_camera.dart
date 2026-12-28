/// Where the app's own replay looks, and when (lib/ui/trip_map.dart).
///
/// Works in flat map coordinates, the web mercator square from 0 to 1 that
/// MapLibre also uses, so a picture of the map and the track drawn over it
/// land on the same spot.
library;

import 'dart:math' as math;

import 'drifts.dart';
import 'geo.dart';
import 'log_csv.dart';

double mercatorX(double lon) => (lon + 180) / 360;
double mercatorY(double lat) {
  final s = math.sin(lat * math.pi / 180);
  return 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
}

/// A north-up look at the map: the point at the middle of the widget and the
/// scale, in logical px for the whole width of the world.
class ReplayCamera {
  const ReplayCamera(this.x, this.y, this.k);

  /// The camera of a MapLibre map: its world is 512 px wide at zoom 0.
  factory ReplayCamera.of(double lat, double lon, double zoom) =>
      ReplayCamera(mercatorX(lon), mercatorY(lat), 512 * math.pow(2, zoom).toDouble());

  /// The closest look that has all of [b] inside the padding of a [w] x [h] widget.
  factory ReplayCamera.fit(GeoBounds b, double w, double h,
      {double left = 0, double top = 0, double right = 0, double bottom = 0, double maxZoom = 18}) {
    final x0 = mercatorX(b.minLon), x1 = mercatorX(b.maxLon), y0 = mercatorY(b.maxLat), y1 = mercatorY(b.minLat);
    final rw = math.max(1.0, w - left - right), rh = math.max(1.0, h - top - bottom);
    var k = 512 * math.pow(2, maxZoom).toDouble();
    if (x1 > x0) k = math.min(k, rw / (x1 - x0));
    if (y1 > y0) k = math.min(k, rh / (y1 - y0));
    // the middle of the box goes to the middle of the space left by the padding
    return ReplayCamera(
        (x0 + x1) / 2 - (left - right) / 2 / k, (y0 + y1) / 2 - (top - bottom) / 2 / k, k);
  }

  final double x, y, k;

  double get zoom => math.log(k / 512) / math.ln2;
  double get lon => x * 360 - 180;
  double get lat => math.atan((math.exp(math.pi * (1 - 2 * y)) - math.exp(-math.pi * (1 - 2 * y))) / 2) * 180 / math.pi;

  /// The look [f] of the way from this one to [to]: an even zoom about the one
  /// point that stays put.
  ReplayCamera towards(ReplayCamera to, double f) {
    if (f <= 0) return this;
    if (f >= 1) return to;
    final kk = k * math.pow(to.k / k, f), a = 1 / k, b = 1 / to.k;
    final u = (b - a).abs() < a * 1e-3 ? f : (1 / kk - a) / (b - a);
    return ReplayCamera(x + (to.x - x) * u, y + (to.y - y) * u, kk);
  }

  /// How much of a [w] x [h] view is bare on the way to [to], at the worst
  /// moment, when all there is to show is the map as seen from each end.
  double bareTowards(ReplayCamera to, double w, double h) {
    (double, double, double, double) rect(ReplayCamera c) =>
        (c.x - w / 2 / c.k, c.y - h / 2 / c.k, c.x + w / 2 / c.k, c.y + h / 2 / c.k);
    (double, double, double, double) cut((double, double, double, double) p, (double, double, double, double) q) =>
        (math.max(p.$1, q.$1), math.max(p.$2, q.$2), math.min(p.$3, q.$3), math.min(p.$4, q.$4));
    double area((double, double, double, double) r) => math.max(0.0, r.$3 - r.$1) * math.max(0.0, r.$4 - r.$2);
    final a = rect(this), b = rect(to);
    var worst = 0.0;
    for (var i = 1; i < 10; i++) {
      final v = rect(towards(to, i / 10)), va = cut(v, a), vb = cut(v, b);
      worst = math.max(worst, 1 - (area(va) + area(vb) - area(cut(va, b))) / area(v));
    }
    return worst;
  }

  /// Whether [o] looks the same: under a pixel out, a [size] px widget over.
  bool sameAs(ReplayCamera o, double size) =>
      (x - o.x).abs() * k < 1 && (y - o.y).abs() * k < 1 && (o.k / k - 1).abs() * size < 1;

  @override
  bool operator ==(Object other) => other is ReplayCamera && other.x == x && other.y == y && other.k == k;
  @override
  int get hashCode => Object.hash(x, y, k);
}

/// What the replay shows from [t] on, until the next view.
class ReplayView {
  const ReplayView(this.t, this.box);
  final int t;
  final GeoBounds box;
}

GeoBounds _box(List<TrackPoint> pts, int i0, int i1, double marginM) {
  final b = GeoBounds.of([for (var i = i0; i <= i1; i++) (pts[i].lat, pts[i].lon)])!;
  final mLat = 111320.0, mLon = 111320.0 * math.cos(b.centerLat * math.pi / 180);
  // at least 160 m across
  final dLat = math.max(marginM / mLat, (160 / mLat - (b.maxLat - b.minLat)) / 2);
  final dLon = math.max(marginM / mLon, (160 / mLon - (b.maxLon - b.minLon)) / 2);
  return GeoBounds(b.minLat - dLat, b.minLon - dLon, b.maxLat + dLat, b.maxLon + dLon);
}

/// The longer side, in degrees of latitude.
double _size(GeoBounds b) =>
    math.max(b.maxLat - b.minLat, (b.maxLon - b.minLon) * math.cos(b.maxLat * math.pi / 180));

/// The views of a replay at [speed] (trip time per screen time). Close in on
/// each drift, back out while motoring (Jason, 2026-12-28), with the same rules
/// as the replay page and the TV review: a drift fills the view with about
/// 100 m round it (160 m across at least); a run between drifts shows the run
/// and the next drift together; a view stays up at least 4 s on screen (1 s for
/// a run), so a short hop goes straight on to the next drift, unless that's too
/// far off to slide to; and drifts one after another in the same place share a
/// view.
List<ReplayView> replayViews(List<TrackPoint> pts, List<Drift> ds, int speed) {
  if (pts.length < 2) return const [];
  final last = pts.length - 1;
  if (ds.isEmpty) return [ReplayView(pts.first.t, _box(pts, 0, last, 60))];
  GeoBounds join(GeoBounds a, GeoBounds b) => GeoBounds(math.min(a.minLat, b.minLat), math.min(a.minLon, b.minLon),
      math.max(a.maxLat, b.maxLat), math.max(a.maxLon, b.maxLon));
  final v = <(int, GeoBounds, bool)>[(pts.first.t, _box(pts, 0, ds.first.i1, 60), true)];
  for (var k = 0; k < ds.length; k++) {
    final d = ds[k];
    v.add((d.startMs, _box(pts, d.i0, d.i1, 100), false));
    v.add((d.endMs, k + 1 < ds.length ? _box(pts, d.i1, ds[k + 1].i1, 60) : _box(pts, d.i0, last, 60), true));
  }
  final hold = 4000 * speed, runHold = 1000 * speed;
  final out = <ReplayView>[];
  var wasRun = false;
  double? least; // the smallest drift in the last view, when it's a view of drifts
  for (var i = 0; i < v.length; i++) {
    final (start, b, run) = v[i];
    final end = i + 1 < v.length ? v[i + 1].$1 : pts.last.t;
    if (run && i > 0 && end - start < hold) {
      if (i + 1 == v.length || end - start < runHold) continue;
      final was = v[i - 1].$2, next = v[i + 1].$2;
      if (_size(join(was, next)) < 2.2 * math.max(_size(was), _size(next))) continue;
    }
    if (!run && least != null) {
      final a = out.last.box;
      final both = join(a, b);
      final small = math.min(least, _size(b));
      if (_size(both) <= small * 2.2) {
        out.last = ReplayView(out.last.t, both);
        least = small;
        continue;
      }
    }
    out.add(ReplayView(out.isEmpty ? start : math.max(start, out.last.t + (wasRun ? runHold : hold)), b));
    least = run ? null : _size(b);
    wasRun = run;
  }
  return out;
}
