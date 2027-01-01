/// Takes the GPS's wander out of the places where nobody was moving.
///
/// Stopped, a GPS doesn't sit still: over minutes it wanders 2 m or so, and now
/// and then 10 or 20 m, at walking speed. Drawn as it was logged that's a
/// scribble at every stop, and the car, the walkers or the boat shuffle about in
/// it (Jason, 2026-12-31: "I'm very interested in reducing the noise when the
/// device is stopped", worst "every time after the car or boat stops").
///
/// On foot it's different: where exactly they were is the point, and standing
/// still as one place was too strong (Jason, 2026-12-31: "With noise, I could
/// see which side of the rocks I was on. Would a 1d Kalman filter be better?
/// Still noisy but in between"). So a walk gets a Kalman filter each way, which
/// takes out the jitter from one second to the next and leaves the rest.
///
/// Only what's drawn is changed. The log, the GPX, the distance, the drifts and
/// the car, walk or boat all come from the points as logged.
library;

import 'dart:math' as math;

import 'drifts.dart';
import 'log_csv.dart';
import 'ways.dart';

const _gapMs = 5 * 60 * 1000;
const _smoothMs = 10 * 1000; // each side

/// What a stop is: this long within [seedM] of its middle. It then goes on for
/// as long as they're within [holdM] of it. Two in a row in the same place are
/// one, if it never got [straysM] away between them.
class _Rule {
  const _Rule(this.ms, this.seedM, this.holdM, {this.straysM = 0});
  final int ms;
  final double seedM, holdM, straysM;
}

// A car creeping at 2.5 km/h does 31 m in 45 s, and a drift can be as slow as
// 0.5 km/h, which is 25 m in 3 minutes. So neither is a stop. A parked car stays
// put until it's driven off, and has 45 m as in ways.dart. On foot there are no
// stops, only [_walk].
const _rules = {
  By.car: _Rule(45 * 1000, 8, 45, straysM: 75),
  By.boat: _Rule(3 * 60 * 1000, 8, 15),
};
const _strays = 0.15;
const _leaveM = 8.0; // the way off starts where they were last this close

// The walk's filter: how far out a fix is at HDOP 1, and how much the walking
// speed changes (m/s after a second). Picked on an hour on the rocks at Yarra
// Bay, a fix a second: 40 minutes around one spot go from 2.2 km of line to 240 m,
// and a walk moves 1.6 m or so. A larger _fixM or smaller _turnMs smooths more.
const _fixM = 3.0, _turnMs = 0.05;

/// The track to draw for the points [p] of a trip, with its catches at [catchMs].
List<TrackPoint> drawnTrack(List<TrackPoint> p, List<int> catchMs, List<Way> ways) =>
    settle(p, ways, findDrifts(p, catchMs, ways: ways));

/// [p] with every point of a stop at the middle of that stop, at no speed, and
/// the stretches on foot lightly smoothed. As many points as [p], at the same times. The [drifts] are left as they are, and
/// so is everything on the move. A stop never goes across a change of [ways], so
/// a short walk from the car to the boat isn't taken for part of either.
List<TrackPoint> settle(List<TrackPoint> p, List<Way> ways, List<Drift> drifts) {
  final n = p.length;
  if (n < 3) return p;
  final out = [...p];
  final drifting = List.filled(n, false);
  for (final d in drifts) {
    drifting.fillRange(d.i0, d.i1 + 1, true);
  }
  for (var a = 0; a < n;) {
    final by = wayAt(ways, p[a].t);
    var b = a;
    while (b + 1 < n && !drifting[a] && !drifting[b + 1] && p[b + 1].t - p[b].t <= _gapMs && wayAt(ways, p[b + 1].t) == by) {
      b++;
    }
    if (!drifting[a] && b - a > 1) {
      by == By.foot ? _walk(p, a, b, out) : _settle(p, a, b, _rules[by]!, out);
    }
    a = b + 1;
  }
  return out;
}

/// Points [first]..[last] through a Kalman filter that expects a steady walk,
/// forwards and then back, so the line neither lags nor leans. North and east
/// are each done on their own.
void _walk(List<TrackPoint> p, int first, int last, List<TrackPoint> out) {
  final n = last - first + 1, o = p[first], mLon = 111320 * math.cos(o.lat * math.pi / 180);
  final dt = [for (var k = 0; k < n; k++) k == 0 ? 0.0 : (p[first + k].t - p[first + k - 1].t) / 1000];
  // The spread is the same for north and east: it doesn't depend on where they are.
  // pa, pb and pc are place, place with speed, and speed; f is after the fix, g before it.
  final gain = List.filled(n, (0.0, 0.0)), f = List.filled(n, (0.0, 0.0, 0.0)), g = List.filled(n, (0.0, 0.0, 0.0));
  var (pa, pb, pc) = (25.0, 0.0, 4.0);
  for (var k = 0; k < n; k++) {
    final d = dt[k], q = _turnMs * _turnMs;
    (pa, pb, pc) = (pa + 2 * d * pb + d * d * pc + q * d * d * d / 3, pb + d * pc + q * d * d / 2, pc + q * d);
    g[k] = (pa, pb, pc);
    final m = _fixM * math.max(p[first + k].hdop ?? 1, 0.8), all = pa + m * m, u = pa / all, v = pb / all;
    gain[k] = (u, v);
    (pa, pb, pc) = (pa - u * pa, pb - u * pb, pc - v * pb);
    f[k] = (pa, pb, pc);
  }

  List<double> smooth(double Function(TrackPoint) at) {
    final x = List.filled(n, 0.0), v = List.filled(n, 0.0);
    for (var k = 0; k < n; k++) {
      final before = k == 0 ? at(p[first]) : x[k - 1] + dt[k] * v[k - 1], was = k == 0 ? 0.0 : v[k - 1];
      final miss = at(p[first + k]) - before;
      x[k] = before + gain[k].$1 * miss;
      v[k] = was + gain[k].$2 * miss;
    }
    for (var k = n - 2; k >= 0; k--) {
      final d = dt[k + 1];
      final (a, b, c) = f[k];
      final (ga, gb, gc) = g[k + 1];
      final det = ga * gc - gb * gb;
      if (det <= 0) continue;
      final ex = x[k + 1] - (x[k] + d * v[k]), ev = v[k + 1] - v[k];
      final ux = (gc * ex - gb * ev) / det, uv = (ga * ev - gb * ex) / det;
      x[k] += (a + d * b) * ux + b * uv;
      v[k] += (b + d * c) * ux + c * uv;
    }
    return x;
  }

  final x = smooth((q) => (q.lon - o.lon) * mLon), y = smooth((q) => (q.lat - o.lat) * 111320);
  for (var k = 0; k < n; k++) {
    final q = p[first + k];
    out[first + k] = TrackPoint(
        time: q.time,
        lat: o.lat + y[k] / 111320,
        lon: o.lon + x[k] / mLon,
        altM: q.altM,
        speedKmh: q.speedKmh,
        courseDeg: q.courseDeg,
        hdop: q.hdop,
        sats: q.sats);
  }
}

void _settle(List<TrackPoint> p, int first, int last, _Rule rule, List<TrackPoint> out) {
  final n = last - first + 1, o = p[first], mLon = 111320 * math.cos(o.lat * math.pi / 180);
  final rx = [for (var k = first; k <= last; k++) (p[k].lon - o.lon) * mLon];
  final ry = [for (var k = first; k <= last; k++) (p[k].lat - o.lat) * 111320];
  int t(int k) => p[first + k].t;
  // the middle one of the 20 seconds around each, so a lone jump does nothing
  final x = List.filled(n, 0.0), y = List.filled(n, 0.0);
  for (var k = 0, a = 0, b = 0; k < n; k++) {
    while (t(k) - t(a) > _smoothMs) {
      a++;
    }
    while (b + 1 < n && t(b + 1) - t(k) <= _smoothMs) {
      b++;
    }
    // as far each way, or the ends would lean inwards
    final w = math.min(k - a, b - k);
    x[k] = _median(rx, k - w, k + w);
    y[k] = _median(ry, k - w, k + w);
  }
  double off(int k, double cx, double cy) => _hypot(x[k] - cx, y[k] - cy);

  final stops = <(int, int)>[];
  for (var i = 0; i < n;) {
    var j = i;
    while (j + 1 < n && t(j) - t(i) < rule.ms) {
      j++;
    }
    if (t(j) - t(i) < rule.ms) break;
    // Most of it, as the wander can stray for a while.
    bool near(double cx, double cy, double m) {
      var out = 0;
      for (var k = i; k <= j; k++) {
        if (off(k, cx, cy) > m) out++;
      }
      return out <= (j - i + 1) * _strays;
    }

    // the quick look first
    var cx = x[i], cy = y[i];
    if (near(cx, cy, 2 * rule.seedM)) {
      cx = _median(x, i, j);
      cy = _median(y, i, j);
    }
    if (!near(cx, cy, rule.seedM)) {
      i++;
      continue;
    }
    // The middle moves with it as more comes in, worked out again each time it's
    // an eighth longer.
    for (var next = j; j + 1 < n && off(j + 1, cx, cy) <= rule.holdM; j++) {
      if (j < next) continue;
      cx = _median(x, i, j);
      cy = _median(y, i, j);
      next = j + math.max(4, (j - i) ~/ 8);
    }
    cx = _median(x, i, j);
    cy = _median(y, i, j);
    // back to where they set off
    var end = j;
    while (end > i && end < n - 1 && off(end, cx, cy) > _leaveM) {
      end--;
    }
    var start = i;
    while (start < end && start > 0 && off(start, cx, cy) > _leaveM) {
      start++;
    }
    // Parked under a roof it can wander further than that and come back.
    if (stops.isNotEmpty && rule.straysM > 0) {
      final (a, b) = stops.last;
      final px = _median(x, a, b), py = _median(y, a, b);
      if (_hypot(cx - px, cy - py) <= rule.holdM && [for (var k = b; k <= start; k++) k].every((k) => off(k, px, py) <= rule.straysM)) {
        stops.removeLast();
        start = a;
      }
    }
    stops.add((start, end));
    i = j + 1;
  }

  for (final (a, b) in stops) {
    final lat = o.lat + _median(y, a, b) / 111320, lon = o.lon + _median(x, a, b) / mLon;
    for (var k = first + a; k <= first + b; k++) {
      final q = p[k];
      out[k] = TrackPoint(
          time: q.time, lat: lat, lon: lon, altM: q.altM, speedKmh: 0, courseDeg: q.courseDeg, hdop: q.hdop, sats: q.sats);
    }
  }
}

double _hypot(double x, double y) => math.sqrt(x * x + y * y);

double _median(List<double> v, int a, int b) {
  final l = v.sublist(a, b + 1)..sort();
  return l[l.length ~/ 2];
}
