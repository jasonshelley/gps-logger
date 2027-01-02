/// The commentary for the replay of a session (docs/tv-review.md, "The
/// commentator"): a calm voice, like golf on the TV, that tells you what you
/// couldn't see at the time. Worked out from the track, the presses, the wind
/// and the earlier sessions at the same place.
///
/// Jason's rules (2027-01-02):
/// - never let on that a fish is coming. A remark comes after the fish it's about;
/// - no advice at the end ("Leave it the advice at the end");
/// - "the time gets a bit repetitive": how long or what time comes up at most
///   three times in a session. The clock on the screen does the rest;
/// - each kind of fact once a session, and nothing about later sessions;
/// - no fish totals for the two together.
library;

import 'dart:math' as math;

import 'drifts.dart';
import 'geo.dart';
import 'log_csv.dart';

/// How much a [Line] matters: left out if there isn't time for it before the
/// next fish, always said, or said once the replay has ended.
enum Say { ifTime, always, atTheEnd }

/// Something to say, from [ms] on, once [after] fish have come.
class Line {
  const Line(this.ms, this.text, {this.say = Say.ifTime, this.after = 0, this.ring});
  final int ms;
  final String text;
  final Say say;
  final int after;

  /// The patch it's about, to draw with every earlier fish.
  final Patch? ring;

  /// As it's written for a voice, which says "Jase" as in "jazz".
  String get spoken => text.replaceAll(RegExp(r'\bJase\b'), 'Jayce');
}

/// A circle on the water.
class Patch {
  const Patch(this.lat, this.lon, this.m);
  final double lat, lon, m;
}

/// A fish: when, whose, and where the boat was.
class Fish {
  const Fish(this.ms, this.who, this.lat, this.lon);
  final int ms;
  final String who;
  final double lat, lon;
}

/// The wind: knots and where it's from.
typedef Wind = ({double kn, double from});

/// A session as the commentator sees it.
class Session {
  Session({
    required this.points,
    required List<(int, String)> catches,
    required this.drifts,
    required this.at,
    this.launchMs,
    this.wind,
  }) {
    for (final (ms, who) in [...catches]..sort((a, b) => a.$1.compareTo(b.$1))) {
      final (lat, lon) = _where(ms);
      fish.add(Fish(ms, who, lat, lon));
    }
    // Waiting about isn't worth a word: no fish, and it went nowhere or was at the ramp.
    final ends = [_where(launchMs ?? startMs), (points.last.lat, points.last.lon)];
    runs = [
      for (final (i, d) in drifts.indexed)
        if (Run(this, d, [for (final f in fish) if (driftAt(drifts, f.ms) == i) f]) case final r
            when r.fish.isNotEmpty || r.metres >= 60 && !ends.any((e) => r.near(e.$1, e.$2, 170)))
          r
    ];
  }

  final List<TrackPoint> points;
  final List<Drift> drifts;

  /// The clock at the place.
  final DateTime Function(int ms) at;

  /// When they got in the boat, if that's known.
  final int? launchMs;
  final Wind? Function(int ms)? wind;
  final List<Fish> fish = [];
  late final List<Run> runs;

  int get startMs => points.first.t;
  int get endMs => points.last.t;
  bool get am => at(launchMs ?? startMs).hour < 12;
  String get part => am ? 'morning' : at(launchMs ?? startMs).hour < 17 ? 'afternoon' : 'evening';
  DateTime get day {
    final t = at(startMs);
    return DateTime.utc(t.year, t.month, t.day);
  }

  (double, double) _where(int ms) {
    var a = 0, b = points.length - 1;
    while (b - a > 1) {
      final m = (a + b) ~/ 2;
      points[m].t <= ms ? a = m : b = m;
    }
    final p = points[a], q = points[b];
    final u = q.t > p.t ? ((ms - p.t) / (q.t - p.t)).clamp(0.0, 1.0) : 0.0;
    return (p.lat + (q.lat - p.lat) * u, p.lon + (q.lon - p.lon) * u);
  }
}

/// A drift and the fish on it.
class Run {
  Run(this.session, this.drift, this.fish)
      : a = drift.startMs,
        b = drift.endMs {
    final l = session.points.sublist(drift.i0, drift.i1 + 1);
    lat = l.fold(0.0, (s, p) => s + p.lat) / l.length;
    lon = l.fold(0.0, (s, p) => s + p.lon) / l.length;
    metres = haversineM(l.first.lat, l.first.lon, l.last.lat, l.last.lon);
  }
  final Session session;
  final Drift drift;
  final int a, b;
  final List<Fish> fish;
  late final double lat, lon, metres;
  double get kmh => metres / math.max(1, b - a) * 3600;
  double get minutes => (b - a) / 60000;
  bool near(double la, double lo, [double m = _sameM]) => haversineM(lat, lon, la, lo) < m;
  List<TrackPoint> get points => session.points.sublist(drift.i0, drift.i1 + 1);
}

/// What the bottom looks like at a place, 0 the darkest there to 1 the palest;
/// null where it isn't known.
typedef Bottom = double? Function(double lat, double lon);

const _sameM = 250.0; // drifts this close are on the same water
const _patchM = 70.0;
// The replay's own pace (DRIVE_X and FISH_S in assets/review/index.html), and how fast the voice goes.
const _pace = 40.0, _fishS = 2.0, _wordS = .38, _breathS = .8;
const _offMs = 5 * 60 * 1000; // the logger was off: the replay skips it

double lineSeconds(String text) => _breathS + text.split(' ').length * _wordS;

/// What's said over the replay of [s]. [earlier] is the sessions before it at the same place, oldest first.
List<Line> commentary(Session s, {List<Session> earlier = const [], required List<String> anglers, String? place, Bottom? bottom}) =>
    s.points.length < 2 ? const [] : _Commentator(s, earlier, anglers, place, bottom).lines();

class _Commentator {
  _Commentator(this.s, List<Session> earlier, this.anglers, this.place, this.bottom)
      : before = [for (final h in earlier) if (h.endMs <= s.startMs && h.runs.isNotEmpty) h] {
    var skipped = 0;
    final p = s.points;
    for (var i = 1; i < p.length; i++) {
      if (p[i].t - p[i - 1].t > _offMs) _gaps.add((p[i - 1].t, skipped += p[i].t - p[i - 1].t));
    }
  }

  final Session s;
  final List<Session> before;
  final List<String> anglers;
  final String? place;
  final Bottom? bottom;
  final _out = <Line>[];
  final _said = <String>{};
  final _gaps = <(int, int)>[];
  int _done = 0; // fish so far
  double _free = 0, _held = 0; // in seconds of the replay: when the voice is free, and how long it has held the boat up

  /// When the replay gets to [ms], in seconds.
  double _when(int ms) {
    final off = _gaps.lastWhere((g) => g.$1 < ms, orElse: () => (0, 0)).$2;
    return (ms - s.startMs - off) / 1000 / _pace + s.fish.where((f) => f.ms < ms).length * _fishS + _held;
  }

  bool _once(String k) => _said.add(k);

  /// Something that has to be said: the boat waits for it if it must.
  void _must(int ms, String text, {bool end = false, Patch? ring}) {
    _free = math.max(_free, _when(ms) + (ms > s.startMs ? _fishS / 2 : 0)) + lineSeconds(text);
    _out.add(Line(ms, text, say: end ? Say.atTheEnd : Say.always, after: _done, ring: ring));
  }

  bool _fits(int ms, String text) {
    final next = s.fish.where((f) => f.ms > ms).firstOrNull?.ms ?? s.endMs;
    return math.max(_free, _when(ms)) + lineSeconds(text) <= _when(next);
  }

  /// Something worth saying if there's time before the next fish.
  bool _may(int ms, String text) {
    if (!_fits(ms, text)) return false;
    _free = math.max(_free, _when(ms)) + lineSeconds(text);
    _out.add(Line(ms, text, after: _done));
    return true;
  }

  List<Line> lines() {
    final V = <List<Run>>[]; // drifts one after another over the same water
    for (final r in s.runs) {
      if (V.isNotEmpty && V.last.any((p) => p.near(r.lat, r.lon))) {
        V.last.add(r);
      } else {
        V.add([r]);
      }
    }
    _open(V);
    var di = 0, fi = 0, blank = 0, blankMin = 0.0;
    for (final (vi, v) in V.indexed) {
      if (vi > 0) {
        fi = _fish(fi, V[vi - 1].last.b + 1);
        _leave(V, vi);
      }
      for (final (k, r) in v.indexed) {
        fi = _fish(fi, r.a);
        di++;
        var spoke = false;
        if (k > 0 && blank > 0 && blankMin >= 12) {
          spoke = _may(r.a, blank == 1 ? 'Nothing on that one.' : blank == 2 ? 'Two drifts in a row with nothing.' : '${cap(number(blank))} drifts now with nothing.');
          if (spoke) blankMin = 0;
        }
        if (!spoke) _unseen(r, v.sublist(0, k + 1));
        fi = _fish(fi, r.b + 1);
        if (r.fish.isEmpty) {
          blank++;
          blankMin += r.minutes;
        } else {
          blank = 0;
          blankMin = 0;
        }
      }
    }
    _fish(fi, 1 << 53); // and any pressed after the last point
    _close(di);
    return _out;
  }

  // ---- the start

  void _open(List<List<Run>> V) {
    final t = s.launchMs ?? s.startMs, d = s.at(t);
    final on = '${_days[d.weekday - 1]} ${s.part}, the ${ordinal(d.day)} of ${_months[d.month - 1]}.';
    final w = s.wind?.call(t), k = w == null ? 0 : _five(w);
    _must(t, '${place == null ? '' : '$place, '}$on${w == null ? '' : k >= 5 ? ' About ${number(k)} kilometres an hour of wind, from the ${_compass(w.from)}.' : ' Hardly any wind.'}');
    if (V.isEmpty) return;
    final first = V.first.first;
    final same = [for (final h in before) if (h.runs.first.near(first.lat, first.lon)) h];
    final part = [for (final h in before) if (h.part == s.part) h];
    final ramp = s._where(t), far = haversineM(ramp.$1, ramp.$2, first.lat, first.lon);
    if (part.length >= 2 && part.every(same.contains)) {
      _may(t, "Straight to the same water again. Every ${s.part} so far, they've started right here.");
    } else if (same.isNotEmpty) {
      _may(t, 'Off to water they know. They started here ${_dayOf(same.last)} as well.');
    } else if (s.launchMs != null) {
      _may(t, before.isEmpty ? 'First stop, ${_far(far)} from the ramp.' : 'Somewhere new to start, ${_far(far)} from the ramp.');
    }
  }

  // ---- from one spot to the next

  void _leave(List<List<Run>> V, int vi) {
    final p = V[vi - 1], r = V[vi].first, t = p.last.b;
    final f = [for (final q in p) ...q.fish];
    if (f.length >= 3) {
      var m = 0.0;
      for (final a in f) {
        for (final b in f) {
          m = math.max(m, haversineM(a.lat, a.lon, b.lat, b.lon));
        }
      }
      if (m < 160 && !_said.contains('patch')) {
        final all = s.fish.where((q) => q.ms <= t).length == f.length;
        final size = m >= 90 && m < 115 ? 'a hundred' : number(math.max(1, (m / 10).round()) * 10);
        if (_may(t, "Every fish ${all ? 'so far' : 'from this spot'} came from a patch about $size metres across. And they've just driven away from it.")) _once('patch');
      }
    }
    final back = V.take(vi - 1).where((u) => u.first.near(r.lat, r.lon)).firstOrNull;
    if (back != null) {
      _may(t, back == V.first ? 'Back to where they started.' : 'Back to where they were before.');
      return;
    }
    final known = [for (final h in before) ...h.runs].any((q) => q.near(r.lat, r.lon));
    final way = '${cap(_far(haversineM(p.last.lat, p.last.lon, r.lat, r.lon)))} to the ${_compass(_bearing(p.last.lat, p.last.lon, r.lat, r.lon))}';
    if (!known && before.isNotEmpty && !_said.contains('new') && _may(t, "$way, and somewhere they haven't fished before on the logger.")) {
      _once('new');
    } else {
      _may(t, '$way.');
    }
  }

  // ---- what they couldn't see, for a quiet stretch. The most telling first, each kind once

  void _unseen(Run r, List<Run> here) {
    final all = <(String, String)>[];
    if (_under(r) case final z?) all.add(('bottom', z));
    final old = [for (final h in before) for (final q in h.runs) if (q.near(r.lat, r.lon)) q.kmh];
    if (old.length >= 4 && here.length >= 2) {
      final x = _median([for (final q in here) q.kmh]) / math.max(.1, _median(old));
      if (x < .7 || x > 1.4) {
        final now = s.wind?.call(r.a), then = [for (final h in before) if (h.wind?.call(h.launchMs ?? h.startMs) case final w?) w.kn];
        final calmer = x < .7 && now != null && then.isNotEmpty && now.kn + 1 < _median(then);
        all.add(('pace', "They're drifting at ${x <= .4 ? 'less than half' : x < .6 ? 'about half' : x < .7 ? 'about two thirds of' : 'well over'} the speed of the earlier trips.${calmer ? " There's less wind about today." : ''}"));
      }
    } else if (r.kmh > .4 && r.kmh < 3) {
      all.add(('pace', "The wind does the steering. They're drifting at ${r.kmh >= .9 && r.kmh < 1.5 ? 'around a quarter of' : r.kmh < .9 ? 'well under a quarter of' : 'around half'} walking pace."));
    }
    final w0 = s.wind?.call(s.launchMs ?? s.startMs), w = s.wind?.call(r.a);
    if (w0 != null && w != null) {
      final more = (w.kn - w0.kn) * _knot, turn = ((w.from - w0.from + 540) % 360 - 180).abs(), k = number(_five(w));
      if (more <= -4) {
        all.add(('wind', _five(w) < 5 ? "The wind's dropped right away." : "The wind's been easing. It's down to about $k kilometres an hour."));
      } else if (more >= 4) {
        all.add(('wind', "The wind's getting up. It's about $k kilometres an hour now."));
      } else if (turn >= 40 && w.kn * _knot >= 8) {
        all.add(('wind', "The wind's moved round to the ${_compass(w.from)}."));
      }
    }
    final then = [
      for (final h in before)
        if ([for (final f in h.fish) if (r.near(f.lat, f.lon, 200)) f.who] case final l when l.isNotEmpty) (h, l)
    ];
    if (then.fold(0, (n, q) => n + q.$2.length) >= 3) {
      String who(List<String> l) => [
            for (final n in [...anglers]..sort((a, b) => l.where((x) => x == b).length - l.where((x) => x == a).length))
              if (l.contains(n)) '$n ${number(l.where((x) => x == n).length)}'
          ].join(', ');
      all.add((
        'history',
        then.length == 1
            ? 'They did well here ${_dayOf(then.first.$1)}. ${who(then.first.$2)}.'
            : "They've done well here before. ${[for (final (h, l) in then.skip(then.length - 2)) '${cap(_dayOf(h))}, ${who(l)}.'].join(' ')}"
      ));
    }
    for (final (k, z) in all) {
      if (!_said.contains(k) && _may(r.a, z)) {
        _once(k);
        return;
      }
    }
  }

  /// The bottom along a drift, from the picture of it.
  String? _under(Run r) {
    final look = bottom;
    if (look == null) return null;
    final p = r.points, step = math.max(1, p.length ~/ 40);
    final v = [for (var i = 0; i < p.length; i += step) ?look(p[i].lat, p[i].lon)];
    if (v.length < 8) return null;
    // the pale and the dark stretches in turn; what's in between doesn't count
    final turns = <(bool, int)>[];
    for (final x in v) {
      if (x > .4 && x < .6) continue;
      final pale = x >= .6;
      if (turns.isNotEmpty && turns.last.$1 == pale) {
        turns.last = (pale, turns.last.$2 + 1);
      } else {
        turns.add((pale, 1));
      }
    }
    turns.removeWhere((q) => q.$2 < v.length * .08);
    final shape = [for (final (i, q) in turns.indexed) if (i == 0 || turns[i - 1].$1 != q.$1) q.$1 ? 'p' : 'd'].join();
    const see = "What they can't see from the boat is";
    return switch (shape) {
      'p' => "$see what's under it. Pale sand, the whole way along.",
      'pd' => "$see the sand running out underneath them. They start over the pale stuff, and drift off the edge of it.",
      'dp' => "$see the bottom changing. They start over the dark, and drift up onto pale sand.",
      'dpd' => '$see a bank of sand, running right underneath them, with the dark on both sides.',
      'pdp' => '$see a dark strip, right across the middle of this drift, with pale sand on both sides.',
      _ when shape.length > 3 => "$see how much the bottom changes. It's pale sand one minute, and something darker the next.",
      _ => null, // all dark says nothing: deep or weed
    };
  }

  // ---- the fish

  Fish? _last;
  final _caught = <String, int>{};
  int _old = 0;
  late final double _longest = [
    for (var i = 1; i < s.fish.length; i++) (s.fish[i].ms - s.fish[i - 1].ms) / 60000
  ].fold(0, math.max);

  /// A remark after each fish from number [i] on, up to [until].
  int _fish(int i, int until) {
    for (; i < s.fish.length && s.fish[i].ms < until; i++) {
      final f = s.fish[i], me = f.who, last = _last;
      final next = i + 1 < s.fish.length ? s.fish[i + 1] : null;
      final soon = next != null && next.ms - f.ms < 200000;
      final mine = _caught[me] = (_caught[me] ?? 0) + 1;
      final his = [for (final n in anglers) if (n != me) _caught[n] ?? 0].fold(0, math.max);
      var z = '$me.', score = mine == his ? " That's ${number(mine)} each." : mine == his + 1 && his > 0 ? ' In front now, ${number(mine)} to ${number(his)}.' : '';
      var more = '';
      final gap = last == null ? 0.0 : (f.ms - last.ms) / 60000;
      if (last == null) {
        z = '$me, first of the day.';
        score = '';
        if (s.runs.isNotEmpty) {
          final wait = (f.ms - s.runs.first.a) / 60000;
          final waits = [
            for (final h in before)
              if (h.part == s.part && h.fish.isNotEmpty && h.runs.first.near(s.runs.first.lat, s.runs.first.lon)) (h.fish.first.ms - h.runs.first.a) / 60000,
            wait
          ];
          final most = waits.reduce(math.max);
          if (waits.length >= 3 && most <= 20 && waits.reduce(math.min) >= 0) {
            more = " Every ${s.part} they've started here, the first fish has come inside ${most <= 15 ? 'a quarter of an hour' : 'twenty minutes'}.";
          } else if (wait >= 60) {
            z = '$me, at last. It took ${_minutes(wait)} to find the first one.';
          }
        }
      } else if (gap >= 25 && gap >= _longest - .01) {
        z = '$me, and that ends ${_minutes(gap)} of nothing.';
      } else if (gap < 4) {
        z = last.who == me ? 'And another for $me.' : 'And $me, ${_once('after') ? 'straight after' : 'right behind'}.';
      } else if (last.who == me) {
        z = '$me again.';
      } else if (gap >= 25) {
        z = '$me, after another long wait.';
      } else if (score.isEmpty) {
        z = 'Now $me.';
      }
      (double, Session, Fish)? near;
      for (final h in before) {
        for (final g in h.fish) {
          final m = haversineM(f.lat, f.lon, g.lat, g.lon);
          if (near == null || m < near.$1) near = (m, h, g);
        }
      }
      if (near != null && near.$1 < 30 && !soon && _old < 2 && last != null) {
        final m = number(math.max(5, 5 * (near.$1 / 5).ceil())), who = near.$3.who == me ? 'another one $me' : 'one ${near.$3.who}';
        more = _old++ == 0 ? " That's within $m metres of $who caught ${_dayOf(near.$2)}." : ' And only about $m metres from $who caught ${_dayOf(near.$2)}.';
      }
      if (more.isEmpty) {
        if (score.startsWith(' In front') && !_once('front')) score = ' That puts $me ahead, ${number(mine)} to ${number(his)}.';
        more = score;
      }
      _last = f;
      _done = i + 1;
      final t = '$z$more', over = next == null ? 0.0 : _when(f.ms) + _fishS / 2 + lineSeconds(t) - _when(next.ms);
      _must(f.ms, t);
      if (over > 0) _held += over;
    }
    return i;
  }

  // ---- the end

  void _close(int drifts) {
    final l = [for (final n in anglers) (n, _caught[n] ?? 0)]..sort((a, b) => b.$2.compareTo(a.$2));
    final (a, x) = l.first;
    final (b, y) = l.length > 1 ? l[1] : ('', 0);
    final end = s.endMs;
    _must(end, end: true, x == 0 ? 'And that was it. Not a fish between them.' : y == x ? 'And that was it. ${cap(number(x))} each.' : 'And that was it. $a ${number(x)}${b.isEmpty ? '' : ', $b ${y == 0 ? 'none' : number(y)}'}.');
    final all = [...before, s], best = before.isEmpty ? null : _best(all);
    if (best != null) {
      final (ring, times, most) = best;
      final n = all.where((h) => h.runs.isNotEmpty).length;
      _must(end, end: true, "Now add every earlier trip. ${most ? 'Look where the fish pile up.' : "There's one patch that stands out."}", ring: ring);
      _must(end, end: true, 'Over all ${number(n)} trips, fish came ${times >= 2.5 ? 'about ${number(times.round())} times' : 'about twice'} as fast inside that ring as anywhere else they drifted.', ring: ring);
      if (_until(all, ring) case final z?) _must(end, end: true, z, ring: ring);
      return;
    }
    final top = s.runs.fold<Run?>(null, (m, r) => r.fish.length > (m?.fish.length ?? 2) ? r : m);
    if (top == null || drifts < 2) return;
    final c = [for (final n in anglers) (n, top.fish.where((f) => f.who == n).length)]..sort((a, b) => b.$2.compareTo(a.$2));
    _must(end, end: true, 'The best of it came on one drift. ${cap([for (final (n, k) in c) if (k > 0) '${number(k)} for $n'].join(' and '))}.');
  }

  /// The patch where the most fish came, how many times as fast as elsewhere on
  /// the drifts, and if that's most of them. Null unless it stands out: six
  /// fish or more from two sessions, and half an hour or more in and out of it.
  (Patch, double, bool)? _best(List<Session> all) {
    final f = [for (final (i, h) in all.indexed) for (final r in h.runs) for (final q in r.fish) (i, q)];
    if (f.length < 6) return null;
    final lat0 = s.points.first.lat, lon0 = s.points.first.lon, kx = 111320 * math.cos(lat0 * math.pi / 180), ky = 111320.0;
    final p = [for (final (i, q) in f) (i, (q.lon - lon0) * kx, (q.lat - lat0) * ky)];
    (int, double, double, double)? top; // fish in it, how far they are from its middle, where
    final tried = <(int, int)>{};
    for (final (_, px, py) in p) {
      for (var gx = ((px - _patchM) / 10).ceil(); gx * 10 <= px + _patchM; gx++) {
        for (var gy = ((py - _patchM) / 10).ceil(); gy * 10 <= py + _patchM; gy++) {
          if (!tried.add((gx, gy))) continue;
          var n = 0, far = 0.0;
          for (final (_, x, y) in p) {
            final m = math.sqrt((x - gx * 10) * (x - gx * 10) + (y - gy * 10) * (y - gy * 10));
            if (m < _patchM) {
              n++;
              far += m;
            }
          }
          if (top == null || n > top.$1 || n == top.$1 && far < top.$2) top = (n, far, gx * 10.0, gy * 10.0);
        }
      }
    }
    final (n, _, x, y) = top!;
    final ring = Patch(lat0 + y / ky, lon0 + x / kx, _patchM);
    bool inIt(double la, double lo) => haversineM(la, lo, ring.lat, ring.lon) < _patchM;
    final days = {for (final (i, q) in f) if (inIt(q.lat, q.lon)) i};
    var inH = 0.0, outH = 0.0;
    for (final h in all) {
      for (final r in h.runs) {
        final l = r.points;
        for (var i = 1; i < l.length; i++) {
          final dt = (l[i].t - l[i - 1].t) / 3600000;
          inIt(l[i].lat, l[i].lon) ? inH += dt : outH += dt;
        }
      }
    }
    if (n < 6 || days.length < 2 || inH < .5 || outH < .5) return null;
    final out = f.length - n, times = n / inH / math.max(out / outH, .3);
    return times < 2 ? null : (ring, times, n > out * .8);
  }

  /// When the patch goes quiet, if they've been there on three days or more and tried it for half an hour after that.
  String? _until(List<Session> all, Patch ring) {
    int clock(Session h, int ms) => h.at(ms).hour * 60 + h.at(ms).minute;
    final times = [for (final h in all) for (final f in h.fish) if (haversineM(f.lat, f.lon, ring.lat, ring.lon) < _sameM) clock(h, f.ms)];
    if (times.length < 8) return null;
    final last = times.reduce(math.max), days = <DateTime>{};
    var late = 0;
    for (final h in all) {
      for (final r in h.runs) {
        if (!r.near(ring.lat, ring.lon)) continue;
        days.add(h.day);
        late += math.max(0, clock(h, r.b) - math.max(clock(h, r.a), last + 1));
      }
    }
    if (days.length < 3 || late < 30 || last >= 17 * 60) return null;
    return "It's been ${last < 720 ? 'an early' : 'a daytime'} spot, too. Nothing there after ${_clock(last)}, on any trip.${late < 120 ? " Mind you, they've hardly tried it later than that." : ''}";
  }

  // ---- words

  /// [h]'s day, as seen from this one.
  String _dayOf(Session h) {
    final n = s.day.difference(h.day).inDays, part = h.part == s.part && n > 0 ? '' : ' ${h.part}';
    if (n == 0) return 'this$part'; // earlier today
    if (n == 1) return 'the day before${part.isEmpty ? '' : ', in the$part'}';
    if (n < 7) return 'on ${_days[h.day.weekday - 1]}$part';
    if (h.day.year != s.day.year) return 'in ${_months[h.day.month - 1]} ${h.day.year}';
    return 'on the ${ordinal(h.day.day)} of ${_months[h.day.month - 1]}';
  }

  static String _clock(int min) {
    final q = (min / 15).round(), h = (q ~/ 4) % 12 == 0 ? 12 : (q ~/ 4) % 12, next = h % 12 + 1;
    return 'about ${const ['', 'quarter past ', 'half past ', 'quarter to '][q % 4]}${number(q % 4 == 3 ? next : h)}';
  }

  static String _minutes(double m) {
    final r = math.max(1, m.round());
    return r < 60 ? '${number(r)} minute${r == 1 ? '' : 's'}' : m < 115 ? 'more than an hour' : 'about ${number((m / 60).round())} hours';
  }

  static String _far(double m) {
    if (m < 95) return 'about ${number(math.max(1, (m / 10).round()) * 10)} metres';
    if (m < 950) return 'about ${(m / 50).round() * 50} metres';
    if (m < 1300) return 'about a kilometre';
    final k = m / 1000, r = k.round();
    return (k - r).abs() < .25 || k >= 10 ? 'about ${number(r)} kilometres' : 'about ${number(k.floor())} and a half kilometres';
  }
}

const _knot = 1.852;
int _five(Wind w) => 5 * (w.kn * _knot / 5).round();
double _median(List<double> l) {
  final o = [...l]..sort();
  return o.length.isOdd ? o[o.length ~/ 2] : (o[o.length ~/ 2 - 1] + o[o.length ~/ 2]) / 2;
}

double _bearing(double la, double lo, double lb, double l2) =>
    (math.atan2((l2 - lo) * math.cos(la * math.pi / 180), lb - la) * 180 / math.pi + 360) % 360;

const _points = ['north', 'north east', 'east', 'south east', 'south', 'south west', 'west', 'north west'];
String _compass(double deg) => _points[((deg % 360 + 22.5) ~/ 45) % 8];
const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _small = [
  'no', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'eleven', 'twelve', 'thirteen', //
  'fourteen', 'fifteen', 'sixteen', 'seventeen', 'eighteen', 'nineteen'
];
const _tens = ['', '', 'twenty', 'thirty', 'forty', 'fifty', 'sixty', 'seventy', 'eighty', 'ninety'];

String cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
String number(int n) => n < 20 ? _small[n] : n < 100 ? _tens[n ~/ 10] + (n % 10 == 0 ? '' : '-${_small[n % 10]}') : '$n';
String ordinal(int n) {
  const odd = {1: 'first', 2: 'second', 3: 'third', 5: 'fifth', 8: 'eighth', 9: 'ninth', 12: 'twelfth', 20: 'twentieth', 30: 'thirtieth'};
  return odd[n] ?? (n < 20 ? '${_small[n]}th' : '${_tens[n ~/ 10]} ${ordinal(n % 10)}');
}
