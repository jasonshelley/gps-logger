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
  const ReplayView(this.t, this.camera);
  final int t;
  final ReplayCamera camera;
}

/// A rectangle on the screen that the track may be in.
typedef ReplayRoom = ({double left, double top, double right, double bottom});

// How a session is split into pictures. The TV review has the same numbers
// (SHOT in assets/review/index.html), so tune both.
const _leastMs = 5000; // on screen
const _natural = 14.0, _other = 22.0; // what a cut costs where a drift or a walk starts or ends, and anywhere else
const _slack = 1.4; // how much wider than it has to be a picture may be, to line it up with the one before
const _stepMs = 100;

/// Drifting, on foot, or the rest: motoring and driving. [weight] is what each
/// second costs, times how wide the picture is; [edgeM] the room round the
/// track; [closeM] how much of the ground there is from top to bottom at the
/// closest.
enum _Kind {
  drift(1, 45, 230),
  walk(1.2, 8, 45),
  ride(.35, 45, 230);

  const _Kind(this.weight, this.edgeM, this.closeM);
  final double weight, edgeM, closeM;
}

class _Box {
  double x0 = double.infinity, y0 = double.infinity, x1 = double.negativeInfinity, y1 = double.negativeInfinity;
  void take(_Box b) {
    x0 = math.min(x0, b.x0);
    y0 = math.min(y0, b.y0);
    x1 = math.max(x1, b.x1);
    y1 = math.max(y1, b.y1);
  }

  void point(double x, double y, double edge) {
    x0 = math.min(x0, x - edge);
    y0 = math.min(y0, y - edge);
    x1 = math.max(x1, x + edge);
    y1 = math.max(y1, y + edge);
  }
}

/// A moment of the replay: where they are, and all they've been over since the
/// last one.
class _Moment {
  _Moment(this.t, this.kind, this.drift, this.x, this.y, this.box);
  final int t, drift;
  final _Kind kind;
  final double x, y;
  final _Box box;
}

class _Picture {
  _Picture(this.t, this.box, this.room, this.k, this.first, this.last)
      : dx = (room.left + room.right) / 2 - (box.x0 + box.x1) / 2 * k,
        dy = (room.top + room.bottom) / 2 - (box.y0 + box.y1) / 2 * k;
  final int t;
  final _Box box;
  final ReplayRoom room;
  final double k;
  final _Moment first, last; // at its start, and at the start of the next
  double dx, dy; // a place on the map is at x * k + dx on the screen
}

/// The views of a replay at [speed] (trip time per screen time) in a [w] x [h]
/// widget. There's no zooming: a session is a few still pictures with straight
/// cuts between them, and only the boat moves (Jason, 2027-01-01: "is smooth
/// zooming the right thing to do at all?", then "I think the fixed zoom
/// works"). As in the TV review:
/// - each picture takes in everything they do while it's up, in one of [rooms],
///   whichever shows it closer;
/// - where to cut is the cheapest way to split the session. A picture costs a
///   little and so does every second in one that's wide, least while motoring.
///   It never cuts within a drift, and rather where a drift or a walk starts or
///   ends than anywhere else;
/// - the pictures are lined up so the boat jumps as little as it can at a cut.
///   Jason, of the first try: "After the cut I didn't know where we were and it
///   took a second to find."
List<ReplayView> replayViews(List<TrackPoint> pts, List<Drift> ds, int speed,
    {List<Way> ways = const [], required double w, required double h, required List<ReplayRoom> rooms}) {
  if (pts.length < 2 || pts.last.t <= pts.first.t) return const [];
  final perM = 1 / (40075016 * math.cos(pts.first.lat * math.pi / 180)); // the world is 1 across
  final xs = [for (final p in pts) mercatorX(p.lon)], ys = [for (final p in pts) mercatorY(p.lat)];

  final q = <_Moment>[];
  final end = pts.last.t;
  // a long session played slowly is looked at less often, so this stays quick
  final step = math.max(_stepMs.toDouble(), (end - pts.first.t) / speed / 3000);
  for (var t = pts.first.t.toDouble(), i = 0, d = 0; t < end;) {
    final now = t.round();
    while (d < ds.length && ds[d].endMs <= now) {
      d++;
    }
    final drift = d < ds.length && ds[d].startMs <= now && ds[d].i1 > ds[d].i0 ? d : -1;
    final kind = drift >= 0
        ? _Kind.drift
        : ways.isNotEmpty && wayAt(ways, now) == By.foot
            ? _Kind.walk
            : _Kind.ride;
    final box = _Box(), edge = kind.edgeM * perM;
    while (i + 2 < pts.length && pts[i + 1].t <= now) {
      i++;
      box.point(xs[i], ys[i], edge);
    }
    final a = pts[i].t, b = pts[i + 1].t, u = b > a ? ((now - a) / (b - a)).clamp(0.0, 1.0) : 0.0;
    final x = xs[i] + (xs[i + 1] - xs[i]) * u, y = ys[i] + (ys[i + 1] - ys[i]) * u;
    q.add(_Moment(now, kind, drift, x, y, box..point(x, y, edge)));
    t += math.max(1, step * replaySpeed(ways, now, end, speed));
  }
  q.last.box.point(xs.last, ys.last, q.last.kind.edgeM * perM);
  final n = q.length;

  // how many widths of the world to a px, at the closest that has it all
  (double, ReplayRoom) fit(_Box b) {
    (double, ReplayRoom)? best;
    for (final r in rooms) {
      final m = math.max((b.x1 - b.x0) / math.max(1, r.right - r.left), (b.y1 - b.y0) / math.max(1, r.bottom - r.top));
      if (best == null || m < best.$1) best = (m, r);
    }
    return best!;
  }

  double closest(_Kind k, ReplayRoom r) => k.closeM * perM / math.max(1, r.bottom - r.top);

  // where it may be cut, and what each costs
  final at = <int>[0], cost = <double>[0];
  for (var i = 1; i < n; i++) {
    final change = q[i].kind != q[i - 1].kind || q[i].drift != q[i - 1].drift;
    if (!change && (i % 5 != 0 || q[i].drift >= 0)) continue;
    at.add(i);
    cost.add(change ? _natural : _other);
  }
  at.add(n);
  final last = at.length - 1;
  final best = List.filled(at.length, double.infinity), from = List.filled(at.length, 0);
  best[0] = 0;
  for (var a = 0; a < last; a++) {
    if (best[a] == double.infinity) continue;
    final b = _Box();
    var seen = 0.0;
    for (var z = a + 1; z <= last; z++) {
      for (var i = at[z - 1]; i < at[z]; i++) {
        b.take(q[i].box);
        seen += step / 1000 * q[i].kind.weight;
      }
      if ((at[z] - at[a]) * step < _leastMs && (a > 0 || z < last)) continue;
      final (m, r) = fit(b);
      final c = best[a] + cost[a] + seen * math.log(math.max(m, closest(_Kind.walk, r)) / perM) / math.ln2;
      if (c < best[z]) {
        best[z] = c;
        from[z] = a;
      }
    }
  }

  final v = <_Picture>[];
  for (var z = last; z > 0; z = from[z]) {
    final a = at[from[z]], e = at[z], b = _Box();
    var walks = 0;
    for (var i = a; i < e; i++) {
      b.take(q[i].box);
      if (q[i].kind == _Kind.walk) walks++;
    }
    final (m, r) = fit(b);
    final k = 1 / math.max(m * _slack, closest(walks * 2 > e - a ? _Kind.walk : _Kind.drift, r));
    v.insert(0, _Picture(q[a].t, b, r, k, q[a], q[math.min(n - 1, e)]));
  }

  // each picture moves towards where the boat is in the ones before and after,
  // as far as it still has in it all it must
  for (var round = 0; round < 80; round++) {
    for (var i = 0; i < v.length; i++) {
      final p = v[i], a = i > 0 ? v[i - 1] : null, z = i + 1 < v.length ? v[i + 1] : null, c = (a == null ? 0 : 1) + (z == null ? 0 : 1);
      if (c == 0) break;
      var x = 0.0, y = 0.0;
      if (a != null) {
        x += p.first.x * (a.k - p.k) + a.dx;
        y += p.first.y * (a.k - p.k) + a.dy;
      }
      if (z != null) {
        x += p.last.x * (z.k - p.k) + z.dx;
        y += p.last.y * (z.k - p.k) + z.dy;
      }
      double keep(double v, double lo, double hi) => math.max(lo, math.min(hi, v));
      p
        ..dx = keep(x / c, p.room.left - p.box.x0 * p.k, p.room.right - p.box.x1 * p.k)
        ..dy = keep(y / c, p.room.top - p.box.y0 * p.k, p.room.bottom - p.box.y1 * p.k);
    }
  }
  return [for (final p in v) ReplayView(p.t, ReplayCamera((w / 2 - p.dx) / p.k, (h / 2 - p.dy) / p.k, p.k))];
}
