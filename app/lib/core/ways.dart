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
/// - a leg over 9 km/h, or over 100 m in 40 seconds, is the boat if it's mostly
///   on the water and the car if it isn't. Any that keeps up over 75 km/h is
///   the car;
/// - a slow leg on land, 20 m or more at walking speed, is on foot, however
///   brief ("There's almost always a small walk from the car to the boat.
///   Walking speed on land is walking"), and so is the way out along the jetty;
/// - anything else is standing about, and stays with what's before or after.
///   Beside the car it's the car, and at the jetty it's the boat.
/// Three checks keep that honest:
/// - it's only the boat if it got under way at some point, or paddled 200 m
///   well out from the shore. Standing on the rocks, the GPS wanders on and off
///   the water but never goes anywhere;
/// - anybody who walks from the car and drives off again walked back to it. If
///   the car moved, it was the car creeping in a queue;
/// - a walk gets 45 m clear of the car, or ends at the boat. Parked, the GPS
///   wanders at walking speed.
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

/// How fast a replay at [speed] (trip time per screen time) goes at [t]. A walk
/// gets at least [walkMs] on screen: at the usual speed the one from the car to
/// the boat is over in a blink (Jason, 2026-12-30, asked whether to slow down
/// for it: "Yes I think so"), and it's long enough for its own close picture. A long one keeps the usual speed.
double replaySpeed(List<Way> ways, int t, int endMs, int speed, {int walkMs = 6000}) {
  for (var i = 0; i < ways.length; i++) {
    final from = ways[i].t, to = i + 1 < ways.length ? ways[i + 1].t : endMs;
    if (ways[i].by == By.foot && t >= from && t < to) return math.min(speed.toDouble(), (to - from) / walkMs);
  }
  return speed.toDouble();
}

const _stillMs = 20 * 1000, _stillM = 8.0; // stood still: this long inside this far
const _stepsMs = 8 * 1000, _strideMs = 5000, _stepsM = 15.0;
const _gapMs = 5 * 60 * 1000;
const _carKmh = 9.0, _surelyCarKmh = 75.0, _surelySteps = 3, _surelyMs = 20 * 1000;
const _walkKmh = 2.5, _walkM = 20.0;
const _ashoreM = -5.0, _jettyM = 35.0; // from the water's edge
const _landingM = -15.0; // out of the boat and back in it: clearly on land
const _backM = 40.0; // back at the car
const _clearM = 45.0, _clearMs = 20 * 1000; // clear of the car
const _awayM = 60.0;
const _runM = 100.0, _runMs = 40 * 1000, _paddleM = 200.0, _paddleOutM = 25.0;
const _shortMs = 60 * 1000;

class _Leg {
  _Leg(this.a, this.b, {required this.still});
  int a, b; // points
  By? by; // null: standing about
  final bool still;
  bool proof = false; // certainly the boat: it went somewhere, afloat
  bool slow = true;
}

List<Way> waysOf(List<TrackPoint> p, List<int> catchMs, Shore? shore) {
  final n = p.length;
  if (n < 3 || shore == null) return const [];
  final depth = [for (final q in p) shore(q.lat, q.lon)];
  if (depth.every((d) => d == null)) return const [];
  double d(int a, int b) => haversineM(p[a].lat, p[a].lon, p[b].lat, p[b].lon);
  double at(int k) => depth[k.clamp(0, n - 1)] ?? 0;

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
    final l = _Leg(a, b, still: still[a]);
    if (!l.still) _judge(l, p, depth, d);
    legs.add(l);
    a = b + 1;
  }

  // A walk with a stop at the water's edge goes on along the jetty.
  void onwards(int i, int step) {
    for (var k = i + step; k >= 0 && k < legs.length; k += step) {
      final l = legs[k];
      if (l.still && at((l.a + l.b) ~/ 2) < _jettyM) continue;
      if (l.still || l.proof || !l.slow || l.by == By.car) return;
      final near = step > 0 ? at(l.a - 1) : at(l.b + 1), far = step > 0 ? at(l.b + 1) : at(l.a - 1);
      if (near < 3 && far < _jettyM) l.by = By.foot;
      return;
    }
  }

  for (var i = 0; i < legs.length; i++) {
    if (legs[i].by == By.foot) onwards(i, 1);
  }
  for (var i = legs.length - 1; i >= 0; i--) {
    if (legs[i].by == By.foot) onwards(i, -1);
  }

  // Runs of legs that pass [ok], as the first and last of each.
  Iterable<(int, int)> runs(bool Function(_Leg) ok) sync* {
    for (var i = 0; i < legs.length; i++) {
      if (!ok(legs[i])) continue;
      var j = i;
      while (j + 1 < legs.length && ok(legs[j + 1])) {
        j++;
      }
      yield (i, j);
      i = j;
    }
  }

  void mark(int i, int j, By? by) {
    for (var k = i; k <= j; k++) {
      legs[k].by = by;
    }
  }

  By? before(int i) => i > 0 ? legs[i - 1].by : null;
  By? after(int j) => j + 1 < legs.length ? legs[j + 1].by : null;

  // only the boat if it went somewhere
  for (final (i, j) in runs((l) => l.by == null || l.by == By.boat).toList()) {
    if (!legs.sublist(i, j + 1).any((l) => l.proof)) mark(i, j, null);
  }
  // From the boat back to the boat, at the water's edge: it never got out.
  for (final (i, j) in runs((l) => l.by == null || l.by == By.foot).toList()) {
    if (before(i) != By.boat || after(j) != By.boat) continue;
    if (![for (var k = legs[i].a; k <= legs[j].b; k++) at(k)].any((v) => v <= _landingM)) mark(i, j, By.boat);
  }
  // From the car back to a car somewhere else: it was the car all along.
  for (final (i, j) in runs((l) => l.by == null || l.by == By.foot).toList()) {
    if (before(i) == By.car && after(j) == By.car && d(legs[i].a, legs[j].b) > _backM) mark(i, j, By.car);
  }
  // Parked, the GPS wanders at walking speed too. A walk gets clear of the car.
  for (final (i, j) in runs((l) => l.by == null || l.by == By.foot).toList()) {
    final x = before(i), y = after(j);
    if (x == By.boat || y == By.boat || (x != By.car && y != By.car)) continue;
    final a = legs[i].a, b = legs[j].b, by = legs[x == By.car ? i : j];
    final car = by.still ? (by.a + by.b) ~/ 2 : (x == By.car ? a : b);
    var clear = false;
    for (int? k = a, from; k! <= b && !clear; k++) {
      if (d(car, k) < _clearM) {
        from = null;
      } else {
        from ??= k;
        clear = p[k].t - p[from].t >= _clearMs;
      }
    }
    if (!clear) mark(i, j, null);
  }
  // Standing about and short legs that together went somewhere, or had a fish.
  for (final (i, j) in runs((l) => l.by == null).toList()) {
    if (before(i) == By.boat || after(j) == By.boat) continue;
    final a = legs[i].a, b = legs[j].b;
    var away = 0;
    for (var k = a + 1; k <= b; k++) {
      if (d(a, k) >= _awayM && p[k].t - p[k - 1].t <= _gapMs) away += p[k].t - p[k - 1].t;
    }
    if (away < _shortMs && !catchMs.any((t) => t >= p[a].t && t <= p[b].t)) continue;
    // from the first step to the last
    var x = i, y = j;
    while (x < y && legs[x].still) {
      x++;
    }
    while (y > x && legs[y].still) {
      y--;
    }
    x == y ? mark(i, j, By.foot) : mark(x, y, By.foot);
  }
  if (legs.every((l) => l.by == null)) return [Way(p.first.t, By.foot)];

  // What's left is standing about.
  double mid(int i, int j) {
    final v = [for (var k = legs[i].a; k <= legs[j].b; k++) at(k)]..sort();
    return v[v.length ~/ 2];
  }

  final parked = [
    for (final l in legs)
      if (l.by == By.car) ...[math.max(0, l.a - 1), math.min(n - 1, l.b + 1)]
  ];
  void fill() {
    for (final (i, j) in runs((l) => l.by == null).toList()) {
      final x = before(i), y = after(j), long = p[legs[j].b].t - p[legs[i].a].t >= _shortMs;
      final By by;
      if (x == By.car || y == By.car) {
        by = By.car;
      } else if (x == null || y == null) {
        // Before anything else, or after it all. On land beside the boat it's the
        // car, with or without a trailer. So is waiting where the car was.
        final other = x ?? y!, k = (legs[i].a + legs[j].b) ~/ 2;
        final beside = x == null && parked.any((q) => d(q, k) <= _backM);
        by = long && mid(i, j) < -3 && (other == By.boat || beside) ? By.car : other;
      } else if (x == y) {
        by = x;
      } else {
        by = mid(i, j) < 0 ? By.foot : By.boat; // at the jetty, they're aboard
      }
      mark(i, j, by);
    }
  }

  fill();
  _join(legs);
  // Nothing lasts under a minute but a walk.
  if (legs.length > 1) {
    for (final l in legs) {
      final ms = p[math.min(n - 1, l.b + 1)].t - p[l.a].t;
      if (l.by != By.foot && ms < _shortMs && legs.any((o) => o != l && o.by != null)) l.by = null;
    }
    fill();
    _join(legs);
  }
  // Stood still covers the last few steps before it and the first few after it,
  // so a change takes those back to the walk they're from (Jason, 2026-12-30:
  // "when it transitions into the car ... the separation is not quite right").
  // The speed from point k to 6 seconds or so on, or back.
  bool walking(int k, int step) {
    var j = k + step;
    while (j > 0 && j < n - 1 && (p[j].t - p[k].t).abs() < _strideMs) {
      j += step;
    }
    if (j < 0 || j >= n || (p[j].t - p[k].t).abs() > _gapMs) return false;
    final kmh = d(k, j) / math.max(1, (p[j].t - p[k].t).abs()) * 3600;
    return kmh >= _walkKmh && kmh <= _carKmh;
  }

  final at0 = [for (final l in legs) l.a];
  for (var i = 1; i < legs.length; i++) {
    final from = legs[i].a;
    var k = from;
    if (legs[i - 1].by == By.foot) {
      while (k < legs[i].b && walking(k, 1) && d(from, k + 1) <= _stepsM) {
        k++;
      }
    } else if (legs[i].by == By.foot) {
      while (k > at0[i - 1] + 1 && walking(k, -1) && d(from, k - 1) <= _stepsM) {
        k--;
      }
    }
    at0[i] = k;
  }
  return [for (final (i, l) in legs.indexed) Way(p[at0[i]].t, l.by!)];
}

void _judge(_Leg l, List<TrackPoint> p, List<double?> depth, double Function(int, int) d) {
  final a = math.max(0, l.a - 1), b = math.min(p.length - 1, l.b + 1);
  var all = 0.0, wet = 0.0, known = 0.0, far = 0.0, top = 0.0;
  var ran = false;
  var fast = 0, fastMs = 0; // steps in a row over 75 km/h
  var surely = false;
  for (var k = a + 1, i = a, r = a; k <= b; k++) {
    final m = d(k - 1, k);
    all += m;
    // Kept up, not one leap: where the GPS dropped out and came back somewhere
    // else, a trip from My Maps has the whole way done in a few seconds.
    final dt = p[k].t - p[k - 1].t;
    if (dt < _gapMs && m > _surelyCarKmh / 3600 * dt) {
      fast++;
      fastMs += dt;
      surely = surely || (fast >= _surelySteps && fastMs >= _surelyMs);
    } else {
      fast = fastMs = 0;
    }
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
    while (p[k].t - p[r].t > _runMs) {
      r++;
    }
    ran = ran || d(r, k) >= _runM;
  }
  l.slow = top <= _carKmh && !ran;
  if (all == 0) return;
  if (surely) {
    l.by = By.car;
    return;
  }
  if (known == 0) return;
  List<double> depths(int a, int b) => [for (var k = a; k <= b; k++) depth[k] ?? 0.0]..sort();
  // The last steps before stopping, and the first after it, look still. On a
  // short walk they're most of it.
  var x = a, y = b;
  while (x > 0 && p[a].t - p[x - 1].t <= _stepsMs) {
    x--;
  }
  while (y + 1 < p.length && p[y + 1].t - p[b].t <= _stepsMs) {
    y++;
  }
  if (l.slow &&
      math.max(top, d(x, y) / (p[y].t - p[x].t) * 3600) >= _walkKmh &&
      math.max(far, d(x, y)) >= math.max(_walkM, all / 2) && // to somewhere, not round and round
      depths(x, y).first <= _ashoreM &&
      (depth[x] ?? 0) < _jettyM &&
      (depth[y] ?? 0) < _jettyM) {
    l.by = By.foot;
  } else if (wet * 2 > known) {
    final v = depths(a, b);
    l.proof = ran || (far >= _paddleM && v[v.length ~/ 2] >= _paddleOutM);
    if (far >= _stillM) l.by = By.boat;
  } else if (!l.slow) {
    l.by = By.car;
  }
}

void _join(List<_Leg> legs) {
  for (var i = legs.length - 1; i > 0; i--) {
    if (legs[i].by != legs[i - 1].by) continue;
    legs[i - 1].b = legs[i].b;
    legs.removeAt(i);
  }
}
