/// The fishing game's achievements: who earned what on a trip, worked out from
/// the trip's catches alone. A copy of the logger's rules (src/game_rules.cpp,
/// docs/game.md): both run the shared cases in test-data/game_cases.txt, so a
/// trip scores the same on the logger and in the app.
///
/// Points come only from achievements; the catch count stays the main number.
library;

import 'dart:math' as math;

enum GameKind {
  firstBlood('First Blood', 25, 'First fish of the trip'),
  earlyBird('Early Bird', 10, 'A fish within 30 min of leaving home'),
  goldenHour('Golden Hour', 10, 'A fish within 45 min of sunrise or sunset'),
  nightOwl('Night Owl', 10, 'A fish after dark'),
  hotStreak('Hot Streak', 25, '3 fish in 20 min'),
  onFire('On Fire', 50, '5 fish in 45 min'),
  hatTrick('Hat Trick', 25, '3 in a row with no one else catching between'),
  droughtBreaker('Drought Breaker', 15, 'First fish in the boat after a dry hour'),
  doubleHookup('Double Hookup', 20, 'Two anglers catch within 5 min'),
  equaliser('Equaliser', 10, 'A catch that ties the leader'),
  leadChange('Lead Change', 10, 'A catch that puts you in front'),
  everyoneScores('Everyone Scores', 25, 'Every angler has a fish within the first hour'),
  tripWinner('Trip Winner', 50, 'Most fish at the end of the trip', atTripEnd: true),
  lastCast('Last Cast', 25, 'Last fish of the trip', atTripEnd: true),
  comeback('Comeback', 50, 'Won the trip after trailing by 3 or more', atTripEnd: true);

  const GameKind(this.label, this.points, this.rule, {this.atTripEnd = false});
  final String label;
  final int points;
  final String rule;
  final bool atTripEnd;

  /// The enum's name as the shared cases write it: "FirstBlood".
  String get id => name[0].toUpperCase() + name.substring(1);
}

class GameCatch {
  const GameCatch({this.time, required this.angler, this.undone = false, this.lat, this.lon});

  /// UTC; null if the clock wasn't set.
  final DateTime? time;

  /// 0-based, in button order.
  final int angler;
  final bool undone;
  final double? lat, lon;
  bool get hasFix => lat != null && lon != null;
}

class GameAward {
  const GameAward(this.kind, this.angler, this.catchIndex);
  final GameKind kind;
  final int angler;

  /// The catch that earned it; null for the trip-end awards.
  final int? catchIndex;

  @override
  String toString() => '${kind.id}:$angler@${catchIndex ?? 'end'}';
}

const _maxAnglers = 4;
const _earlyBirdS = 30 * 60;
const _goldenS = 45 * 60;
const _hotStreakS = 20 * 60;
const _hotStreakFish = 3;
const _onFireS = 45 * 60;
const _onFireFish = 5;
const _hatTrickFish = 3;
const _droughtS = 60 * 60;
const _hookupS = 5 * 60;
const _everyoneS = 60 * 60;
const _comebackDeficit = 3;

/// Every award for the trip, in the order earned (trip-end awards last).
/// [anglers] is how many are playing; [start] when the trip started (null if
/// unknown); [fromHome] whether it started by leaving home (Early Bird);
/// [over] whether it has ended (the trip-end awards).
List<GameAward> scoreTrip(
  List<GameCatch> catches, {
  int anglers = 2,
  DateTime? start,
  bool fromHome = false,
  bool over = false,
}) {
  final out = <GameAward>[];
  final na = anglers.clamp(1, _maxAnglers);
  final startS = start == null ? 0 : start.millisecondsSinceEpoch ~/ 1000;

  final counts = List.filled(na, 0);
  final maxTrail = List.filled(na, 0);
  var first = true;
  var lastBoat = startS;
  var runAngler = -1, runLen = 0;
  final streak = List.generate(na, (_) => <int>[]);
  final recent = List.generate(na, (_) => <int>[]);
  final onFire = List.filled(na, false);
  final earlyBird = List.filled(na, false);
  final pairable = List<int>.filled(na, -1);
  final inFirstHour = List.filled(na, false);
  var everyone = false;
  var lastIdx = -1;

  for (var i = 0; i < catches.length; i++) {
    final c = catches[i];
    if (c.undone || c.angler < 0 || c.angler >= na) continue;
    final a = c.angler;
    final u = c.time == null ? 0 : c.time!.millisecondsSinceEpoch ~/ 1000;
    lastIdx = i;

    if (first) {
      out.add(GameAward(GameKind.firstBlood, a, i));
      first = false;
    }
    if (fromHome && startS != 0 && u != 0 && !earlyBird[a] && u >= startS && u - startS <= _earlyBirdS) {
      out.add(GameAward(GameKind.earlyBird, a, i));
      earlyBird[a] = true;
    }
    if (u != 0 && c.hasFix) {
      final sun = gameSunTimes(u, c.lat!, c.lon!);
      var golden = false;
      if (sun != null) {
        final dr = u - sun.rise, ds = u - sun.set;
        golden = dr.abs() <= _goldenS || ds.abs() <= _goldenS;
      }
      if (golden) {
        out.add(GameAward(GameKind.goldenHour, a, i));
      } else if (gameDayPart(u, c.lat!, c.lon!) == DayPart.night) {
        out.add(GameAward(GameKind.nightOwl, a, i));
      }
    }
    if (u != 0 && lastBoat != 0 && u - lastBoat >= _droughtS) out.add(GameAward(GameKind.droughtBreaker, a, i));
    if (u != 0) lastBoat = u;

    if (a == runAngler) {
      runLen++;
    } else {
      runAngler = a;
      runLen = 1;
    }
    if (runLen == _hatTrickFish) {
      out.add(GameAward(GameKind.hatTrick, a, i));
      runLen = 0;
    }

    if (u != 0) {
      final s = streak[a];
      if (s.length == _hotStreakFish) s.removeAt(0);
      s.add(u);
      if (s.length == _hotStreakFish && u - s.first <= _hotStreakS) {
        out.add(GameAward(GameKind.hotStreak, a, i));
        s.clear();
      }
      final r = recent[a];
      if (r.length == _onFireFish) r.removeAt(0);
      r.add(u);
      if (!onFire[a] && r.length == _onFireFish && u - r.first <= _onFireS) {
        out.add(GameAward(GameKind.onFire, a, i));
        onFire[a] = true;
      }
      var paired = -1;
      for (var b = 0; b < na; b++) {
        if (b == a || pairable[b] < 0) continue;
        final pt = catches[pairable[b]].time;
        final pu = pt == null ? 0 : pt.millisecondsSinceEpoch ~/ 1000;
        if (pu != 0 && u >= pu && u - pu <= _hookupS) {
          paired = b;
          break;
        }
      }
      if (paired >= 0) {
        out.add(GameAward(GameKind.doubleHookup, a, i));
        out.add(GameAward(GameKind.doubleHookup, paired, i));
        pairable[paired] = -1;
        pairable[a] = -1;
      } else {
        pairable[a] = i;
      }
    }

    var others = 0;
    for (var b = 0; b < na; b++) {
      if (b != a && counts[b] > others) others = counts[b];
    }
    final before = counts[a]++;
    if (others > 0 && before < others && counts[a] == others) out.add(GameAward(GameKind.equaliser, a, i));
    if (others > 0 && before <= others && counts[a] > others) out.add(GameAward(GameKind.leadChange, a, i));
    final top = counts.reduce(math.max);
    for (var b = 0; b < na; b++) {
      if (top - counts[b] > maxTrail[b]) maxTrail[b] = top - counts[b];
    }

    if (na >= 2 && startS != 0 && u != 0 && u >= startS && u - startS <= _everyoneS) inFirstHour[a] = true;
    if (na >= 2 && !everyone && inFirstHour.every((x) => x)) {
      everyone = true;
      for (var b = 0; b < na; b++) {
        out.add(GameAward(GameKind.everyoneScores, b, i));
      }
    }
  }

  if (over && lastIdx >= 0) {
    final top = counts.reduce(math.max);
    final winners = [for (var b = 0; b < na; b++) if (counts[b] == top) b];
    for (final b in winners) {
      out.add(GameAward(GameKind.tripWinner, b, null));
    }
    out.add(GameAward(GameKind.lastCast, catches[lastIdx].angler, null));
    if (winners.length == 1 && maxTrail[winners.first] >= _comebackDeficit) {
      out.add(GameAward(GameKind.comeback, winners.first, null));
    }
  }
  return out;
}

/// Each angler's points from [awards].
List<int> gameTotals(List<GameAward> awards, int anglers) {
  final out = List.filled(anglers, 0);
  for (final a in awards) {
    if (a.angler < anglers) out[a.angler] += a.kind.points;
  }
  return out;
}

// ---- The sun, as the logger works it out (src/daypart.cpp) ----
// A separate copy from astro.dart on purpose: the game must match the logger
// to the second, and this is the logger's method.

enum DayPart { morning, daytime, evening, night }

const _deg = math.pi / 180.0;

double _fmod(double a, double b) => a - b * (a / b).truncateToDouble();

/// Sunrise or sunset in local mean solar hours, or null if it doesn't happen;
/// then [upOut] says whether the sun stays up.
double? _event(int doy, double lat, double lon, bool rising, List<bool> upOut) {
  final lngHour = lon / 15.0;
  final t = doy + ((rising ? 6.0 : 18.0) - lngHour) / 24.0;
  final m = 0.9856 * t - 3.289;
  final l = _fmod(m + 1.916 * math.sin(m * _deg) + 0.020 * math.sin(2 * m * _deg) + 282.634 + 720.0, 360.0);
  var ra = _fmod(math.atan(0.91764 * math.tan(l * _deg)) / _deg + 720.0, 360.0);
  ra += (l / 90.0).floorToDouble() * 90.0 - (ra / 90.0).floorToDouble() * 90.0;
  ra /= 15.0;
  final sinDec = 0.39782 * math.sin(l * _deg);
  final cosDec = math.cos(math.asin(sinDec));
  final cosH = (math.cos(90.833 * _deg) - sinDec * math.sin(lat * _deg)) / (cosDec * math.cos(lat * _deg));
  if (cosH > 1) {
    upOut[0] = false;
    return null;
  }
  if (cosH < -1) {
    upOut[0] = true;
    return null;
  }
  final h = (rising ? 360.0 - math.acos(cosH) / _deg : math.acos(cosH) / _deg) / 15.0;
  final tt = h + ra - 0.06571 * t - 6.622;
  return _fmod(tt + 48.0, 24.0);
}

/// Sunrise and sunset (UTC seconds) on the local solar day containing [utcS],
/// or null if the sun doesn't rise or set that day.
({int rise, int set})? gameSunTimes(int utcS, double lat, double lon, [List<bool>? upOut]) {
  final up = upOut ?? [true];
  final offset = (lon / 15.0 * 3600.0).round();
  final local = utcS + offset;
  final d = DateTime.fromMillisecondsSinceEpoch(local * 1000, isUtc: true);
  final midnightUtc = local - (d.hour * 3600 + d.minute * 60 + d.second) - offset;
  final doy = d.difference(DateTime.utc(d.year)).inDays + 1;
  final hr = _event(doy, lat, lon, true, up);
  if (hr == null) return null;
  final hs = _event(doy, lat, lon, false, up);
  if (hs == null) return null;
  return (rise: midnightUtc + (hr * 3600.0).round(), set: midnightUtc + (hs * 3600.0).round());
}

DayPart gameDayPart(int utcS, double lat, double lon) {
  final up = [true];
  final s = gameSunTimes(utcS, lat, lon, up);
  if (s == null) return up[0] ? DayPart.daytime : DayPart.night;
  if (utcS < s.rise - 45 * 60) return DayPart.night;
  if (utcS < s.rise + 2 * 3600) return DayPart.morning;
  if (utcS < s.set - 75 * 60) return DayPart.daytime;
  if (utcS < s.set + 45 * 60) return DayPart.evening;
  return DayPart.night;
}
