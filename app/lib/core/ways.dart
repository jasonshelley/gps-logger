/// How the logger was getting about at each moment: in the car, on foot or in
/// the boat. Every replay shows the one it was (Jason, 2026-12-29: "When the
/// track is on land, it should be a car. By detecting transitions we could show
/// a car, walking, or the boat").
///
/// Nobody changes from one to another on the move. So the track is cut at the
/// places it stood still, each leg between them gets one answer from the whole
/// of it, and a change goes back to the standing still before the leg that gave
/// it away ("We may need to wait to be sure, but then backtrack for a better
/// starting point"):
/// - a leg mostly on the water, or a slow one that ends or starts on it
///   (launching, coming in), is the boat;
/// - another leg over 9 km/h is the car, and any over 75 km/h;
/// - another slow leg that gets 60 m or more away is on foot, and so is a
///   string of short ones that does, or one with a fish;
/// - anything else is standing about, and stays with the leg before or after:
///   the car first, then the boat. On land before the first launch, or after
///   the boat comes out, it's the car, with the boat on its trailer.
/// The boat has to have been under way at some point, afloat: 100 m in 40
/// seconds, or 200 m well out from the shore. Standing on the rocks, the GPS
/// wanders on and off the water but never goes anywhere (Jason, 2026-12-30).
/// Where the water isn't known, nothing is said.
library;

import 'dart:math' as math;

import 'geo.dart';
import 'log_csv.dart';
import 'shore.dart';

/// In the order the replay link counts them.
enum By { boat, car, foot }

/// From [t] (ms) on, until the next one.
class Way {
  const Way(this.t, this.by);
  final int t;
  final By by;
  @override
  String toString() => '$by@$t';
}

/// How they were getting about at [t]. The boat when it isn't known.
By wayAt(List<Way> ways, int t) {
  var by = ways.isEmpty ? By.boat : ways.first.by;
  for (final w in ways) {
    if (w.t > t) break;
    by = w.by;
  }
  return by;
}

const _stillMs = 20 * 1000, _stillM = 8.0; // stood still: this long inside this far
const _gapMs = 5 * 60 * 1000;
const _carKmh = 9.0, _surelyCarKmh = 75.0;
const _walkM = 60.0;
const _afloatM = 5.0, _boatOutM = 25.0;
const _runM = 100.0, _runMs = 40 * 1000, _paddleM = 200.0;
const _shortMs = 60 * 1000;

class _Leg {
  _Leg(this.a, this.b, (By?, bool) by, {required this.still})
      : by = by.$1,
        proof = by.$2;
  int a, b; // points
  By? by; // null: standing about
  final bool still;
  final bool proof; // certainly the boat: it went somewhere, afloat
}

List<Way> waysOf(List<TrackPoint> p, List<int> catchMs, Shore? shore) {
  final n = p.length;
  if (n < 3 || shore == null) return const [];
  final depth = [for (final q in p) shore(q.lat, q.lon)];
  if (depth.every((d) => d == null)) return const [];
  double d(int a, int b) => haversineM(p[a].lat, p[a].lon, p[b].lat, p[b].lon);

  // where it stood still
  final still = List.filled(n, false);
  for (var i = 0, j = 0; i < n; i++) {
    if (j < i) j = i;
    while (j + 1 < n && p[j].t - p[i].t < _stillMs && d(i, j + 1) <= _stillM && p[j + 1].t - p[j].t <= _gapMs) {
      j++;
    }
    if (p[j].t - p[i].t >= _stillMs) still.fillRange(i, j + 1, true);
  }

  final legs = <_Leg>[];
  for (var a = 0; a < n;) {
    var b = a;
    while (b + 1 < n && still[b + 1] == still[a] && p[b + 1].t - p[b].t <= _gapMs) {
      b++;
    }
    legs.add(_Leg(a, b, still[a] ? (null, false) : _leg(p, depth, math.max(0, a - 1), math.min(n - 1, b + 1), d), still: still[a]));
    a = b + 1;
  }

  // Standing about and short legs that together went somewhere, or had a fish.
  void walks() {
    for (var i = 0; i < legs.length; i++) {
      if (legs[i].by != null) continue;
      var j = i;
      while (j + 1 < legs.length && legs[j + 1].by == null) {
        j++;
      }
      final a = legs[i].a, b = legs[j].b;
      final afloat = (i > 0 && legs[i - 1].by == By.boat) || (j + 1 < legs.length && legs[j + 1].by == By.boat);
      final fish = !afloat && catchMs.any((t) => t >= p[a].t && t <= p[b].t);
      var away = 0;
      for (var k = a + 1; k <= b; k++) {
        if (d(a, k) >= _walkM && p[k].t - p[k - 1].t <= _gapMs) away += p[k].t - p[k - 1].t;
      }
      if (fish || (!afloat && away >= _shortMs)) {
        // from the first step to the last
        var x = i, y = j;
        while (x < y && legs[x].still) {
          x++;
        }
        while (y > x && legs[y].still) {
          y--;
        }
        final all = x == y; // it hardly moved
        for (var k = all ? i : x; k <= (all ? j : y); k++) {
          legs[k].by = By.foot;
        }
      }
      i = j;
    }
  }

  // On land before the first launch, or after the last landing.
  double mid(_Leg l) => ([for (var k = l.a; k <= l.b; k++) depth[k] ?? 0]..sort())[(l.b - l.a) ~/ 2];
  void trailer(_Leg l) {
    if (l.by == null && mid(l) < -3 && p[l.b].t - p[l.a].t >= _shortMs) l.by = By.car;
  }

  // The boat goes somewhere at some point before the next change.
  for (var i = 0; i < legs.length; i++) {
    bool afloat(_Leg l) => l.by == null || l.by == By.boat;
    if (!afloat(legs[i])) continue;
    var j = i;
    while (j + 1 < legs.length && afloat(legs[j + 1])) {
      j++;
    }
    if (!legs.sublist(i, j + 1).any((l) => l.proof)) {
      for (var k = i; k <= j; k++) {
        legs[k].by = null;
      }
    }
    i = j;
  }
  walks();
  if (legs.every((l) => l.by == null)) return [Way(p.first.t, By.foot)];
  final first = legs.indexWhere((l) => l.by != null), last = legs.lastIndexWhere((l) => l.by != null);
  if (first > 0 && legs[first].by == By.boat) trailer(legs.first);
  if (last >= 0 && last < legs.length - 1 && legs[last].by == By.boat) trailer(legs.last);
  _fill(legs);
  _join(legs);

  // nothing lasts under a minute
  if (legs.length > 1) {
    for (final l in legs) {
      if (p[l.b].t - p[l.a].t < _shortMs && legs.any((o) => o != l && o.by != null)) l.by = null;
    }
    _fill(legs);
    _join(legs);
  }
  return [for (final l in legs) Way(p[l.a].t, l.by!)];
}

(By?, bool) _leg(List<TrackPoint> p, List<double?> depth, int a, int b, double Function(int, int) d) {
  var all = 0.0, wet = 0.0, known = 0.0, far = 0.0, top = 0.0;
  for (var k = a + 1, i = a; k <= b; k++) {
    final m = d(k - 1, k);
    all += m;
    if (depth[k] != null) {
      known += m;
      if (depth[k]! > 0) wet += m;
    }
    far = math.max(far, d(a, k));
    // the speed over 15 seconds or so, as one bad fix can jump
    while (p[k].t - p[i + 1].t >= 15000) {
      i++;
    }
    if (p[k].t - p[i].t >= 10000 && p[k].t - p[i].t < _gapMs) top = math.max(top, d(i, k) / (p[k].t - p[i].t) * 3600);
  }
  if (all == 0) return (null, false);
  if (top > _surelyCarKmh) return (By.car, false);
  if (known == 0) return (null, false);
  final from = depth[a] ?? 0, to = depth[b] ?? 0;
  if (wet * 2 > known) {
    final deep = ([for (var k = a; k <= b; k++) depth[k] ?? 0]..sort())[(b - a) ~/ 2];
    // under way: 100 m in 40 seconds, which no wobble does
    var ran = false;
    for (var k = a, i = a; k <= b && !ran; k++) {
      while (p[k].t - p[i].t > _runMs) {
        i++;
      }
      ran = d(i, k) >= _runM;
    }
    final proof = ran || (far >= _paddleM && deep >= _boatOutM);
    return (far >= _stillM ? By.boat : null, proof);
  }
  if (top > _carKmh) return (By.car, false);
  if (from > _afloatM || to > _afloatM) return (By.boat, false);
  return (far >= _walkM ? By.foot : null, false);
}

/// Standing about goes with the leg on one side: the car's first (it's parked,
/// or has the boat on its trailer), then the boat's.
void _fill(List<_Leg> legs) {
  for (var i = 0; i < legs.length; i++) {
    if (legs[i].by != null) continue;
    var j = i;
    while (j + 1 < legs.length && legs[j + 1].by == null) {
      j++;
    }
    final before = i > 0 ? legs[i - 1].by : null, after = j + 1 < legs.length ? legs[j + 1].by : null;
    final by = [By.car, By.boat, By.foot].where((w) => w == before || w == after).firstOrNull;
    for (var k = i; k <= j; k++) {
      legs[k].by = by;
    }
    i = j;
  }
}

void _join(List<_Leg> legs) {
  for (var i = legs.length - 1; i > 0; i--) {
    if (legs[i].by != legs[i - 1].by) continue;
    legs[i - 1].b = legs[i].b;
    legs.removeAt(i);
  }
}
