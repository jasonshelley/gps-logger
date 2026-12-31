/// Takes the GPS's wander out of the places where nobody was moving.
///
/// Stopped, a GPS doesn't sit still: over minutes it wanders 2 m or so, and now
/// and then 10 or 20 m, at walking speed. Drawn as it was logged that's a
/// scribble at every stop, and the car, the walkers or the boat shuffle about in
/// it (Jason, 2026-12-31: "I'm very interested in reducing the noise when the
/// device is stopped", worst "every time after the car or boat stops").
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

// A walk is over 2.5 km/h, which is 31 m in 45 s, and a drift can be as slow as
// 0.5 km/h, which is 25 m in 3 minutes. So neither is a stop. A parked car stays
// put until it's driven off, and has 45 m as in ways.dart.
const _rules = {
  By.car: _Rule(45 * 1000, 8, 45, straysM: 75),
  By.foot: _Rule(45 * 1000, 8, 20),
  By.boat: _Rule(3 * 60 * 1000, 8, 15),
};
const _strays = 0.15;
const _leaveM = 8.0; // the way off starts where they were last this close

/// The track to draw for the points [p] of a trip, with its catches at [catchMs].
List<TrackPoint> drawnTrack(List<TrackPoint> p, List<int> catchMs, List<Way> ways) =>
    settle(p, ways, findDrifts(p, catchMs, ways: ways));

/// [p] with every point of a stop at the middle of that stop, at no speed. As
/// many points as [p], at the same times. The [drifts] are left as they are, and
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
    if (!drifting[a] && b - a > 1) _settle(p, a, b, _rules[by]!, out);
    a = b + 1;
  }
  return out;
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
