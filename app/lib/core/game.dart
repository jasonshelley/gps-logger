/// The fishing game's awards: who earned what in a session, worked out from the
/// session's catches alone. A copy of the logger's rules (src/game_rules.cpp,
/// docs/game.md): both run the shared cases in test-data/game_cases.txt, so a
/// session scores the same on the logger and in the app.
///
/// The game uses only what the logger records reliably: who pressed, how many,
/// roughly where (each catch is placed on the drift it was made on, good to
/// about 50 m) and the boat's track. Nothing depends on the exact moment of a
/// press, there are no points, and every award is one angler's own.
library;

import 'dart:math' as math;
import 'dart:typed_data';

enum GameKind {
  explorer('Explorer', 'Fish at 3 spots at least 500 m apart in one session'),
  hotSpot('Hot Spot', '3 of your fish on one drift'),
  sessionWinner('Session Winner', 'Most fish at the end of the session', atSessionEnd: true);

  const GameKind(this.label, this.rule, {this.atSessionEnd = false});
  final String label;
  final String rule;
  final bool atSessionEnd;

  /// The enum's name as the shared cases write it: "HotSpot".
  String get id => name[0].toUpperCase() + name.substring(1);
}

class GameCatch {
  const GameCatch({required this.angler, this.undone = false, this.lat, this.lon, this.drift = 0});

  /// 0-based, in button order.
  final int angler;
  final bool undone;
  final double? lat, lon;

  /// Which drift of the session it was made on ([assignDrifts]).
  final int drift;
  bool get hasFix => lat != null && lon != null;
}

class GameAward {
  const GameAward(this.kind, this.angler, this.catchIndex);
  final GameKind kind;
  final int angler;

  /// The catch that earned it; null for the session-end awards.
  final int? catchIndex;

  @override
  String toString() => '${kind.id}:$angler@${catchIndex ?? 'end'}';
}

const _maxAnglers = 4;
const explorerM = 500.0;
const _explorerSpots = 3;
const _hotSpotFish = 3;

/// Motoring: a run of at least [motorS] seconds at [motorKmh] or faster. The
/// first catch after one starts a new drift (the logger's game::DriftTracker).
const motorKmh = 6.0;
const motorS = 60;

/// Metres between two points (haversine), as the logger works it out.
double distanceM(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0, d = math.pi / 180.0;
  final dLat = (lat2 - lat1) * d, dLon = (lon2 - lon1) * d;
  final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * d) * math.cos(lat2 * d) * math.sin(dLon / 2) * math.sin(dLon / 2);
  return 2 * r * math.asin(math.sqrt(h));
}

/// The drift each catch was made on, from the track: [track] is (UTC seconds,
/// speed in km/h or null) in time order, [catches] the catches' UTC seconds (null
/// if unknown) in press order. The same rule as the logger: the first catch
/// after a run of motoring starts a new drift, numbered from 1.
List<int> assignDrifts(List<(int, double?)> track, List<int?> catches) {
  final out = <int>[];
  var drift = 0, moved = true, fastFrom = 0, k = 0;
  for (final t in catches) {
    // The track up to this catch (a catch with no time stays on the drift before it).
    while (t != null && k < track.length && track[k].$1 <= t) {
      final (u, v) = track[k++];
      if (v == null || v < motorKmh || u == 0) {
        fastFrom = 0;
      } else {
        if (fastFrom == 0) fastFrom = u;
        if (u - fastFrom >= motorS) moved = true;
      }
    }
    if (moved) {
      drift++;
      moved = false;
    }
    out.add(drift);
  }
  return out;
}

/// Every award for the session, in the order earned (session-end awards last).
/// [anglers] is how many are playing; [over] whether the session has ended.
List<GameAward> scoreSession(List<GameCatch> catches, {int anglers = 2, bool over = false}) {
  final out = <GameAward>[];
  final na = anglers.clamp(1, _maxAnglers);
  final counts = List.filled(na, 0);
  final spots = List.generate(na, (_) => <(double, double)>[]);
  final driftOf = List.filled(na, -1);
  final onDrift = List.filled(na, 0);
  var any = false;

  for (var i = 0; i < catches.length; i++) {
    final c = catches[i];
    if (c.undone || c.angler < 0 || c.angler >= na) continue;
    final a = c.angler;
    any = true;
    counts[a]++;

    // The logger keeps positions as floats: compare at that precision.
    if (c.hasFix && spots[a].length < _explorerSpots) {
      final lat = _f32(c.lat!), lon = _f32(c.lon!);
      if (spots[a].every((s) => distanceM(s.$1, s.$2, lat, lon) >= explorerM)) {
        spots[a].add((lat, lon));
        if (spots[a].length == _explorerSpots) out.add(GameAward(GameKind.explorer, a, i));
      }
    }

    if (c.drift != driftOf[a]) {
      driftOf[a] = c.drift;
      onDrift[a] = 0;
    }
    if (++onDrift[a] == _hotSpotFish) out.add(GameAward(GameKind.hotSpot, a, i));
  }

  if (over && any) {
    final top = counts.reduce(math.max);
    for (var b = 0; b < na; b++) {
      if (counts[b] == top) out.add(GameAward(GameKind.sessionWinner, b, null));
    }
  }
  return out;
}

double _f32(double v) {
  final b = ByteData(4)..setFloat32(0, v);
  return b.getFloat32(0);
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
