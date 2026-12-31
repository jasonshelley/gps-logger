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
import 'ways.dart';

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

GeoBounds _box(List<TrackPoint> pts, int i0, int i1, double marginM, [double leastM = 160]) {
  final b = GeoBounds.of([for (var i = i0; i <= i1; i++) (pts[i].lat, pts[i].lon)])!;
  final mLat = 111320.0, mLon = 111320.0 * math.cos(b.centerLat * math.pi / 180);
  final dLat = math.max(marginM / mLat, (leastM / mLat - (b.maxLat - b.minLat)) / 2);
  final dLon = math.max(marginM / mLon, (leastM / mLon - (b.maxLon - b.minLon)) / 2);
  return GeoBounds(b.minLat - dLat, b.minLon - dLon, b.maxLat + dLat, b.maxLon + dLon);
}

/// The longer side, in degrees of latitude.
double _size(GeoBounds b) =>
    math.max(b.maxLat - b.minLat, (b.maxLon - b.minLon) * math.cos(b.maxLat * math.pi / 180));

const _viewMs = 4000; // a view stays up this long
const _closeKmh = 6.0, _slowKmh = 14.0;
const _lookMs = 15000; // each side, for the speed
const _hopM = 100.0;
const _gapMs = 5 * 60 * 1000;
const _leastM = [160.0, 480.0, 1200.0]; // across, for each kind of view

/// A stretch between drifts at much the same speed: [tier] 0 is stopped,
/// walking or creeping, 1 motoring slowly and 2 fast.
class _Stretch {
  _Stretch(this.i0, this.i1, this.tier, this.ms, this.walk);
  int i0, i1; // points
  int tier;
  double ms; // on screen
  bool walk;
}

/// The track from point [a] to [z], cut by speed. The shortest joins a
/// neighbour until all are long enough. If it goes anywhere the view has to be
/// as wide as it needs, so it keeps off a walk, and with nothing else to join
/// it stays as it is.
List<_Stretch> _cutUp(List<TrackPoint> p, int a, int z, int speed, List<Way> ways) {
  double d(int a, int b) => haversineM(p[a].lat, p[a].lon, p[b].lat, p[b].lon);
  final l = <_Stretch>[];
  void together() {
    for (var k = 1; k < l.length;) {
      final q = l[k - 1], r = l[k];
      if (q.tier != r.tier) {
        k++;
        continue;
      }
      q
        ..i1 = r.i1
        ..ms += r.ms
        ..walk = q.walk || r.walk;
      l.removeAt(k);
    }
  }

  for (var k = a, i = a, j = a; k < z; k++) {
    final gap = p[k + 1].t - p[k].t > _gapMs;
    if (i > k || j < k) i = j = k;
    while (p[k].t - p[i].t > _lookMs) {
      i++;
    }
    while (i > 0 && p[k].t - p[i - 1].t <= _lookMs) {
      i--;
    }
    j = math.max(j, k + 1);
    while (j + 1 < p.length && p[j + 1].t - p[k].t <= _lookMs) {
      j++;
    }
    final kmh = gap ? 0.0 : d(i, j) / math.max(1000, p[j].t - p[i].t) * 3600;
    final walk = ways.isNotEmpty && wayAt(ways, p[k].t) == By.foot;
    final tier = walk || kmh < _closeKmh ? 0 : (kmh < _slowKmh ? 1 : 2);
    final ms = (p[k + 1].t - p[k].t) / replaySpeed(ways, p[k].t, p.last.t, speed);
    if (l.isNotEmpty && l.last.tier == tier) {
      l.last
        ..i1 = k + 1
        ..ms += ms
        ..walk = l.last.walk || walk;
    } else {
      l.add(_Stretch(k, k + 1, tier, ms, walk));
    }
  }
  bool hop(_Stretch q) {
    for (var k = q.i0 + 1; k <= q.i1; k++) {
      if (d(q.i0, k) >= _hopM) return false;
    }
    return true;
  }

  int cost(_Stretch q, int k) => k < 0 || k >= l.length || (l[k].walk && !hop(q)) ? 99 : (l[k].tier - q.tier).abs();
  while (true) {
    var n = -1;
    for (var k = 0; k < l.length; k++) {
      final q = l[k];
      if (q.ms >= _viewMs || q.walk || math.min(cost(q, k - 1), cost(q, k + 1)) == 99) continue;
      if (n < 0 || q.ms < l[n].ms) n = k;
    }
    if (n < 0) return l;
    final q = l[n], back = cost(q, n - 1) < cost(q, n + 1), to = back ? l[n - 1] : l[n + 1];
    to.ms += q.ms;
    if (!hop(q)) to.tier = math.max(to.tier, q.tier);
    back ? to.i1 = q.i1 : to.i0 = q.i0;
    l.removeAt(n);
    together();
  }
}

/// The views of a replay at [speed] (trip time per screen time). The slower
/// they go, the closer it is (Jason, 2026-12-30: "How about making the zoom
/// relative to the speed?"), with the same rules as the replay page and the TV
/// review:
/// - a drift fills the view with about 100 m round it (160 m across at least);
/// - between drifts there's a view for each stretch at much the same speed.
///   Stopped, walking or creeping is close, so the ramp is one view from
///   parking the car to the boat leaving. Motoring slowly is wider, and fast is
///   wider still. The last before a drift has the drift in it;
/// - a view stays up at least 4 s on screen, but for a walk. A short hop goes
///   straight on to the next drift, unless that's too far off to slide to;
/// - the replay stops while the camera moves, so a view that wouldn't be about
///   twice as close or as wide as the last shares it, and so do drifts one
///   after another in the same place.
List<ReplayView> replayViews(List<TrackPoint> pts, List<Drift> ds, int speed, {List<Way> ways = const []}) {
  if (pts.length < 2) return const [];
  final last = pts.length - 1;
  GeoBounds join(GeoBounds a, GeoBounds b) => GeoBounds(math.min(a.minLat, b.minLat), math.min(a.minLon, b.minLon),
      math.max(a.maxLat, b.maxLat), math.max(a.maxLon, b.maxLon));
  final hold = _viewMs * speed;
  final v = <({int t, GeoBounds box, int tier, bool walk, bool drift})>[];
  void run(int a, int z, int to) {
    for (final q in _cutUp(pts, a, z, speed, ways)) {
      final end = q.tier > 0 && q.i1 == z ? to : q.i1;
      v.add((
        t: pts[q.i0].t,
        box: _box(pts, q.i0, end, 60, _leastM[q.tier]),
        tier: q.tier,
        walk: q.walk,
        drift: false
      ));
    }
  }

  var from = 0;
  for (final d in ds) {
    if (d.i1 <= d.i0) continue;
    if (d.i0 > from) {
      final was = v.lastOrNull;
      final far = was != null &&
          was.drift &&
          pts[d.i0].t - pts[from].t >= 1000 * speed &&
          _size(join(was.box, _box(pts, d.i0, d.i1, 100))) >= 2.2 * math.max(_size(was.box), _size(_box(pts, d.i0, d.i1, 100)));
      if (was == null || far || pts[d.i0].t - pts[from].t >= hold) run(from, d.i0, d.i1);
    }
    v.add((t: d.startMs, box: _box(pts, d.i0, d.i1, 100), tier: 0, walk: false, drift: true));
    from = d.i1;
  }
  if (from < last && (v.isEmpty || pts[last].t - pts[from].t >= hold)) run(from, last, last);

  final out = <ReplayView>[];
  var least = 0.0;
  ({int tier, bool walk, bool drift})? was;
  for (final q in v) {
    if (was != null && (was.drift == q.drift || (was.tier == 0 && q.tier == 0))) {
      final both = join(out.last.box, q.box), small = math.min(least, _size(q.box));
      if (_size(both) <= small * (was.tier != q.tier && (was.walk || q.walk) ? 1.5 : 2.2)) {
        out.last = ReplayView(out.last.t, both);
        least = small;
        was = (tier: was.tier, walk: was.walk || q.walk, drift: was.drift || q.drift);
        continue;
      }
    }
    // the last view, of a hop or a short drift, isn't cut short, but for a walk
    final stay = was == null || was.walk || q.walk ? 0 : (was.drift ? hold : 1000 * speed);
    out.add(ReplayView(out.isEmpty ? q.t : math.max(q.t, out.last.t + stay), q.box));
    least = _size(q.box);
    was = (tier: q.tier, walk: q.walk, drift: q.drift);
  }
  return out;
}
