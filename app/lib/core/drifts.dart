/// Finds the drifts in a trip: the slow stretches between motoring runs.
///
/// The same rule as the replay page (web/replay/index.html, prepare()) and
/// the TV review, so a drift is the same drift everywhere:
/// - a break of over 5 minutes in the track splits it;
/// - speed is taken over a couple of fixes either side; over 5 km/h is
///   motoring, anything else is slow;
/// - a burst of speed that ends up within 60 m of where it began is slow,
///   and a slow stretch under 3 minutes is motoring;
/// - only a slow stretch with a real run (100 m or more) of motoring on both
///   sides is a drift, so the ramp at either end never counts;
/// - a drift with no fish that never moved 30 m, or sits on top of the time at
///   the ramp, is dropped, and so are fishless first and last drifts in the
///   same place as each other (waiting about before and after);
/// - a short, slow motor to adjust position ends a drift, and the next starts
///   after it ([_withoutMoves]);
/// - a drift ends where the boat turns or picks up for the next move, not where
///   it's under way ([_cleanEnd]).
library;

import 'dart:math' as math;

import 'geo.dart';
import 'log_csv.dart';
import 'ways.dart';

const _gapMs = 5 * 60 * 1000;
const _driftKmh = 5.0;
const _minDriftMs = 3 * 60 * 1000;
const _burstM = 60.0;
const _runM = 100.0;
const _samePlaceM = 200.0;
// A move to adjust position: this fast at least, and this many times the
// drift's own speed; it goes on until down to the lower pair.
const _moveKmh = 2.5, _moveTimes = 2.0;
const _moveEndKmh = 2.0, _moveEndTimes = 1.5;
const _moveM = 15.0;
const _moveWindowMs = 6000; // each side
// How a drift was going lately: from 150 to 40 seconds before its end.
const _latelyMs = 150 * 1000, _endMs = 40 * 1000, _knownMs = 30 * 1000;
const _cutMs = 90 * 1000; // at most, off the end
const _pressMs = 45 * 1000; // a fish this soon after a drift still counts for it (driftAt)
const _lostMs = 60 * 1000, _lostM = 30.0;
const _turned = 50 * math.pi / 180;

/// A drift: track points [i0]..[i1], inclusive.
class Drift {
  const Drift(this.i0, this.i1, this.startMs, this.endMs);
  final int i0, i1;
  final int startMs, endMs;
}

enum _M { gap, slow, moving }

/// With [ways], only a stretch in the boat is a drift: waiting at the shops isn't.
List<Drift> findDrifts(List<TrackPoint> p, List<int> catchMs, {List<Way> ways = const []}) {
  final n = p.length;
  if (n < 3) return const [];
  double d(int a, int b) => haversineM(p[a].lat, p[a].lon, p[b].lat, p[b].lon);
  final m = List<_M>.generate(n, (k) => k > 0 && p[k].t - p[k - 1].t > _gapMs ? _M.gap : _M.slow);
  for (var k = 0; k < n; k++) {
    var a = k, b = k;
    while (a > 0 && k - a < 2 && m[a] != _M.gap) {
      a--;
    }
    while (b < n - 1 && b - k < 2 && m[b + 1] != _M.gap) {
      b++;
    }
    var dist = 0.0;
    for (var q = a; q < b; q++) {
      dist += d(q, q + 1);
    }
    final dtS = (p[b].t - p[a].t) / 1000;
    final kmh = b > a ? dist / (dtS < 1 ? 1 : dtS) * 3.6 : 0.0;
    if (m[k] != _M.gap && kmh > _driftKmh) m[k] = _M.moving;
  }
  List<(int, int)> stretches(_M w) {
    final l = <(int, int)>[];
    for (var k = 0; k < n; k++) {
      if (m[k] != w) continue;
      var j = k;
      while (j + 1 < n && m[j + 1] == w) {
        j++;
      }
      l.add((k, j));
      k = j;
    }
    return l;
  }

  void mark(Iterable<(int, int)> l, _M w) {
    for (final (a, b) in l.toList()) {
      for (var q = a; q <= b; q++) {
        m[q] = w;
      }
    }
  }

  mark(stretches(_M.moving).where((r) => d(r.$1 > 0 ? r.$1 - 1 : 0, r.$2 < n - 1 ? r.$2 + 1 : n - 1) < _burstM), _M.slow);
  mark(stretches(_M.slow).where((r) => p[r.$2].t - p[r.$1].t < _minDriftMs), _M.moving);
  final runs = stretches(_M.moving).where((r) {
    var dist = 0.0;
    for (var k = r.$1 + 1; k <= r.$2; k++) {
      dist += d(k - 1, k);
    }
    return dist >= _runM;
  }).toList();
  final all = stretches(_M.slow);
  var slow = all.where((s) => runs.any((r) => r.$2 < s.$1) && runs.any((r) => r.$1 > s.$2)).toList();
  slow = slow.where((s) => wayAt(ways, (p[s.$1].t + p[s.$2].t) ~/ 2) == By.boat).toList();
  bool fish((int, int) s) => catchMs.any((c) => c >= p[s.$1].t && c <= p[s.$2].t);
  // every 5th fix is plenty to tell whether two stretches touch
  bool near((int, int) a, (int, int) b) {
    for (var x = a.$1; x <= a.$2; x += 5) {
      for (var y = b.$1; y <= b.$2; y += 5) {
        if (d(x, y) < _samePlaceM) return true;
      }
    }
    return false;
  }

  final ends = all.where((q) => !slow.contains(q)).toList();
  slow = slow.where((s) {
    if (fish(s)) return true;
    var moved = false;
    for (var q = s.$1; q <= s.$2 && !moved; q++) {
      moved = d(q, s.$1) >= 30;
    }
    return moved && !ends.any((q) => near(s, q));
  }).toList();
  if (slow.length > 1) {
    final s0 = slow.first, s1 = slow.last;
    if (!fish(s0) && !fish(s1) && d(s0.$2, s1.$1) < _samePlaceM) slow = slow.sublist(1, slow.length - 1);
  }
  return [
    for (final s in slow)
      for (final (a, b) in _withoutMoves(p, s, fish).map((q) => _cleanEnd(p, q, fish))) Drift(a, b, p[a].t, p[b].t)
  ];
}

/// The parts of a slow stretch [s] that are drifting (Jason, 2026-12-29: the
/// drifts didn't "account for small adjustments in position where we motor
/// slowly"). A move stands out against the drift's own speed, whatever the wind
/// is doing: on the Bemm sessions the boat drifts at 0.5 to 1.8 km/h and moves
/// at 4 to 10 km/h for up to about a minute. The slowing down and speeding up at
/// the ends come off too. A move with a fish in it stays in the drift, and a
/// part under 3 minutes with no fish is motoring.
List<(int, int)> _withoutMoves(List<TrackPoint> p, (int, int) s, bool Function((int, int)) fish) {
  final (a, b) = s;
  final v = List<double>.generate(b - a + 1, (n) {
    var i = a + n, j = i;
    while (i > a && p[a + n].t - p[i].t < _moveWindowMs) {
      i--;
    }
    while (j < b && p[j].t - p[a + n].t < _moveWindowMs) {
      j++;
    }
    return j > i ? haversineM(p[i].lat, p[i].lon, p[j].lat, p[j].lon) / (p[j].t - p[i].t) * 3600 : 0;
  });
  // The middle speed by time, not by point: a replay link thinned to fit has
  // fewer points where the boat goes slowly.
  final order = [for (var n = 0; n < v.length; n++) n]..sort((x, y) => v[x].compareTo(v[y]));
  int ms(int n) => p[math.min(b, a + n + 1)].t - p[math.max(a, a + n - 1)].t;
  var left = [for (final n in order) ms(n)].fold(0, (x, y) => x + y) / 2, own = 0.0;
  for (final n in order) {
    own = v[n];
    if ((left -= ms(n)) <= 0) break;
  }
  final from = math.max(_moveKmh, _moveTimes * own), until = math.max(_moveEndKmh, _moveEndTimes * own);
  final parts = <(int, int)>[];
  var start = a;
  for (var i = a; i <= b; i++) {
    if (v[i - a] <= until) continue;
    var j = i, top = v[i - a];
    while (j < b && v[j + 1 - a] > until) {
      j++;
      top = math.max(top, v[j - a]);
    }
    final atEnd = i == a || j == b;
    final far = haversineM(p[i].lat, p[i].lon, p[j].lat, p[j].lon) >= _moveM;
    if (top > from && (atEnd || far) && !fish((i, j))) {
      if (i > start) parts.add((start, i));
      start = j;
    }
    i = j;
  }
  if (b > start) parts.add((start, b));
  parts.removeWhere((q) => p[q.$2].t - p[q.$1].t < _minDriftMs && !fish(q));
  return parts.isEmpty ? [s] : parts;
}

/// [q] without the start of the next move at its end (Jason, 2026-12-30: "we
/// stop drifting in one direction and we change direction, and there's a little
/// bit of a move, and then it sets off"). The slow speeds let through the first
/// 6 to 24 seconds of that on nearly every Bemm drift. So from the end back,
/// points come off while the boat is going half as fast again as it drifted
/// lately, or over 50 degrees off that way. The start stays: its hook, as the
/// engine is cut, "looks perfect".
(int, int) _cleanEnd(List<TrackPoint> p, (int, int) q, bool Function((int, int)) fish) {
  final a = q.$1;
  var b = q.$2;
  // out of sight for a while, and come back somewhere else: that wasn't drifting
  while (b > a + 1 &&
      p[b].t - p[b - 1].t > _lostMs &&
      haversineM(p[b - 1].lat, p[b - 1].lon, p[b].lat, p[b].lon) >= _lostM &&
      !fish((b - 1, b))) {
    b--;
  }
  final end = p[b].t;
  // speed and way from one point to another
  (double, double) go(int i, int j) {
    final x = (p[j].lon - p[i].lon) * math.cos(p[i].lat * math.pi / 180), y = p[j].lat - p[i].lat;
    return (haversineM(p[i].lat, p[i].lon, p[j].lat, p[j].lon) / math.max(1000, p[j].t - p[i].t) * 3600, math.atan2(y, x));
  }

  int back(int ms) {
    var k = b;
    while (k > a && end - p[k].t < ms) {
      k--;
    }
    return k;
  }

  final i = back(_latelyMs), j = back(_endMs);
  if (p[j].t - p[i].t < _knownMs) return (a, b);
  final (own, way) = go(i, j);
  final fast = math.max(1.5 * own, own + 0.6), known = math.max(0.5 * own, 0.4);
  var k = b;
  while (k > j && end - p[k].t < _cutMs) {
    final (v, w) = go(k - 1, math.min(p.length - 1, k + 1));
    final off = math.acos(math.cos(w - way).clamp(-1.0, 1.0)) > _turned;
    if (!(v > fast || (off && v >= known)) || (end - p[k - 1].t > _pressMs && fish((k - 1, b)))) break;
    k--;
  }
  return (a, k);
}

/// The highest level a dot can have: the first of each stretch.
const dotMaxLevel = 17;

/// A dot on the track off the drifts.
class TrackDot {
  const TrackDot(this.t, this.lat, this.lon, this.speedKmh, this.level);
  final int t;
  final double lat;
  final double lon;
  final double speedKmh;
  final int level;
}

/// The dots for the track off the drifts, [stepM] apart. Each is that far from
/// the last one in a straight line, not along the track, so a boat sitting
/// still doesn't pile them up. They fall between the points where those are
/// further apart. A dot's level is how many times its number along the stretch
/// halves evenly (the first of a stretch gets [dotMaxLevel]), so the dots of
/// level l and up are about stepM * 2^l apart, and zooming out can drop every
/// second dot without moving any.
List<TrackDot> trackDots(List<TrackPoint> pts, List<bool> inDrift, double stepM, {int gapMs = 5 * 60 * 1000}) {
  final out = <TrackDot>[];
  if (pts.isEmpty || stepM <= 0) return out;
  const mLat = 111320.0;
  final mLon = mLat * math.cos(pts.first.lat * math.pi / 180);
  double x(TrackPoint p) => (p.lon - pts.first.lon) * mLon;
  double y(TrackPoint p) => (p.lat - pts.first.lat) * mLat;
  var n = 0;
  double? lx, ly;
  void put(TrackPoint a, TrackPoint b, double u) {
    var lv = 0;
    if (n == 0) {
      lv = dotMaxLevel;
    } else {
      for (var k = n; k.isEven && lv < dotMaxLevel; k >>= 1) {
        lv++;
      }
    }
    n++;
    lx = x(a) + (x(b) - x(a)) * u;
    ly = y(a) + (y(b) - y(a)) * u;
    out.add(TrackDot(a.t + ((b.t - a.t) * u).round(), a.lat + (b.lat - a.lat) * u, a.lon + (b.lon - a.lon) * u,
        b.speedKmh ?? 0, lv));
  }

  for (var i = 1; i < pts.length; i++) {
    final a = pts[i - 1], b = pts[i];
    if (inDrift[i] || b.t - a.t > gapMs) {
      n = 0;
      lx = ly = null;
      continue;
    }
    if (lx == null) put(a, b, 0);
    final dx = x(b) - x(a), dy = y(b) - y(a), len2 = dx * dx + dy * dy;
    if (len2 == 0) continue;
    var from = 0.0;
    while (true) {
      // the next place on the way from a to b that is a step from the last dot
      final ex = x(a) - lx!, ey = y(a) - ly!, h = ex * dx + ey * dy;
      final z = h * h - len2 * (ex * ex + ey * ey - stepM * stepM);
      if (z < 0) break;
      final u = (math.sqrt(z) - h) / len2;
      if (u <= from || u > 1) break;
      put(a, b, u);
      from = u;
    }
  }
  return out;
}

/// How far apart the points of a walk are drawn, and sent to the TV and in links.
const double walkStepM = 2;

/// The stretches on foot, each as the points its line goes through (Jason,
/// 2026-12-31: "I'd like the walking to be lines rather than dots"). Points
/// under [stepM] from the last one are passed over. It was 8 m until 2027-01-01,
/// but that hid which side of the rocks they were on (stops.dart). [inDrift] as in [trackDots].
List<List<int>> walkLines(List<TrackPoint> p, List<Way> ways, List<bool> inDrift, {double stepM = walkStepM, int gapMs = 5 * 60 * 1000}) {
  final out = <List<int>>[];
  if (!ways.any((w) => w.by == By.foot)) return out;
  List<int>? line;
  void end(int i) {
    if (line == null) return;
    if (line!.last != i) line!.add(i);
    out.add(line!);
    line = null;
  }

  for (var i = 1; i < p.length; i++) {
    if (inDrift[i] || p[i].t - p[i - 1].t > gapMs || wayAt(ways, p[i - 1].t) != By.foot) {
      end(i - 1);
      continue;
    }
    line ??= [i - 1];
    final a = p[line!.last];
    if (haversineM(a.lat, a.lon, p[i].lat, p[i].lon) >= stepM) line!.add(i);
  }
  if (p.isNotEmpty) end(p.length - 1);
  return out;
}

/// Which of [ds] a fish caught at [t] counts for: the drift it was caught on,
/// or just before or after it, since a press is often late. -1 for none. The
/// same as the replay page and the TV review.
int driftAt(List<Drift> ds, int t) {
  var best = -1, gap = 60 * 1000;
  for (final (i, d) in ds.indexed) {
    final g = t < d.startMs ? d.startMs - t : (t > d.endMs ? t - d.endMs : 0);
    if (g < gap || (g == gap && best < 0)) {
      gap = g;
      best = i;
    }
  }
  return best;
}
