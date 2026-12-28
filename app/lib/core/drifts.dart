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
///   same place as each other (waiting about before and after).
library;

import 'geo.dart';
import 'log_csv.dart';

const _gapMs = 5 * 60 * 1000;
const _driftKmh = 5.0;
const _minDriftMs = 3 * 60 * 1000;
const _burstM = 60.0;
const _runM = 100.0;
const _samePlaceM = 200.0;

/// A drift: track points [i0]..[i1], inclusive.
class Drift {
  const Drift(this.i0, this.i1, this.startMs, this.endMs);
  final int i0, i1;
  final int startMs, endMs;
}

enum _M { gap, slow, moving }

List<Drift> findDrifts(List<TrackPoint> p, List<int> catchMs) {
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
  return [for (final (a, b) in slow) Drift(a, b, p[a].t, p[b].t)];
}

/// Dots are at least this far apart on the ground at their lowest level.
const dotStepM = 8.0;
const dotMaxLevel = 14;

/// The dots for the track off the drifts: (point index, level). A dot goes
/// down when the boat is [dotStepM] or more from the last dot (not along the
/// track, so a boat sitting still doesn't pile them up). Its level is how many
/// times its number along the stretch halves evenly (the first of a stretch
/// gets [dotMaxLevel]), so showing only levels >= l leaves dots about
/// 8·2^l m apart, and zooming out drops every second dot without moving any.
List<(int, int)> trackDots(List<TrackPoint> pts, List<bool> inDrift, {int gapMs = 5 * 60 * 1000}) {
  final out = <(int, int)>[];
  var n = 0;
  TrackPoint? last;
  for (var i = 0; i < pts.length; i++) {
    final p = pts[i];
    final gap = i > 0 && p.t - pts[i - 1].t > gapMs;
    if (inDrift[i] || gap) {
      n = 0;
      last = null;
      if (inDrift[i]) continue;
    }
    if (last != null && haversineM(last.lat, last.lon, p.lat, p.lon) < dotStepM) continue;
    var lv = 0;
    if (n == 0) {
      lv = dotMaxLevel;
    } else {
      for (var k = n; k.isEven && lv < dotMaxLevel; k >>= 1) {
        lv++;
      }
    }
    out.add((i, lv));
    n++;
    last = p;
  }
  return out;
}
