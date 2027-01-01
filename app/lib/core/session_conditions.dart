/// One line on what a session was like: "NE wind, about 20 km/h · mostly clear
/// · small chop". Worked out on the phone from the hourly weather record and
/// the track. Rough on purpose: tried on five Bemm sessions (docs/app.md,
/// "Conditions"), all in fine weather.
library;

import 'dart:math' as math;

import 'conditions.dart';
import 'drifts.dart';
import 'geo.dart';
import 'log_csv.dart';
import 'shore.dart';
import 'ways.dart';

const _stepMs = 10 * 60 * 1000;
// Drifts that say where the wind is from: long enough to have a clear way, and
// not so long that the boat was probably anchored or being steered.
const _driftMinMs = 4 * 60 * 1000, _driftMaxMs = 30 * 60 * 1000;
const _driftMinM = 100.0;
const _driftsNeeded = 3;
const _fetchStepM = 25.0, _fetchMaxM = 10000.0;

/// Null when there's no wind record for the session.
String? conditionsLine({
  required HourlySeries? weather,
  required int startMs,
  required int endMs,
  required List<TrackPoint> track,
  required List<Drift> drifts,
  List<Way> ways = const [],
  Shore? shore,
}) {
  if (weather == null) return null;
  var times = [for (var t = startMs; t <= endMs; t += _stepMs) t];
  final afloat = [for (final t in times) if (wayAt(ways, t) == By.boat) t];
  final boat = afloat.isNotEmpty;
  if (boat) times = afloat;

  final kmh = <int, double>{};
  for (final t in times) {
    final kn = weather.at('wind_speed_10m', t);
    if (kn != null) kmh[t] = kn * 1.852;
  }
  if (kmh.isEmpty) return null;
  final mean = _mean(kmh.values), low = kmh.values.reduce(math.min), high = kmh.values.reduce(math.max);
  final from = _windFrom(weather, kmh, boat ? drifts : const [], track);

  final parts = <String>[_wind(mean, low, high, from)];
  final cloud = [for (final t in kmh.keys) ?_cloud(weather, t)];
  if (cloud.isNotEmpty) parts.add(_sky(_mean(cloud)));
  if (boat && shore != null && from != null) {
    final chop = _chop(track, kmh, from, shore);
    if (chop != null) parts.add(chop);
  }
  return parts.join(' · ');
}

double _mean(Iterable<double> v) => v.reduce((a, b) => a + b) / v.length;

String _wind(double mean, double low, double high, double? from) {
  if (high < 5) return 'Hardly any wind';
  int five(double v) => math.max(5, (v / 5).round() * 5);
  final way = from == null ? 'Wind' : '${_eight(from)} wind';
  final a = five(low), b = five(high);
  return high - low >= 10 && a != b ? '$way, about $a to $b km/h' : '$way, about ${five(mean)} km/h';
}

String _eight(double deg) => const ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'][((deg % 360) / 45 + 0.5).floor() % 8];

/// The middle of some directions in degrees, each with a weight, and how well
/// they agree (1 is exactly).
(double, double)? _middle(Iterable<(double, double)> l) {
  var x = 0.0, y = 0.0, w = 0.0;
  for (final (deg, k) in l) {
    x += k * math.sin(deg * math.pi / 180);
    y += k * math.cos(deg * math.pi / 180);
    w += k;
  }
  if (w == 0) return null;
  return ((math.atan2(x, y) * 180 / math.pi) % 360, math.sqrt(x * x + y * y) / w);
}

/// Where the wind was from. The boat's own drifts know better than the weather
/// record, which can miss a sea breeze (Bemm, 24 February 2023). Null when it's
/// anyone's guess: the wind went round, or the drifts went against the record,
/// as in a current.
double? _windFrom(HourlySeries weather, Map<int, double> kmh, List<Drift> drifts, List<TrackPoint> p) {
  final r = _middle([
    for (final e in kmh.entries)
      if (weather.nearest('wind_direction_10m', e.key) case final deg?) (deg, e.value)
  ]);
  final ways = [
    for (final d in drifts)
      if (d.endMs - d.startMs >= _driftMinMs && d.endMs - d.startMs <= _driftMaxMs)
        if (haversineM(p[d.i0].lat, p[d.i0].lon, p[d.i1].lat, p[d.i1].lon) >= _driftMinM) (_bearing(p[d.i1], p[d.i0]), 1.0)
  ];
  final own = ways.length >= _driftsNeeded ? _middle(ways) : null;
  if (own != null && own.$2 >= 0.8) {
    if (r == null || r.$2 < 0.6) return own.$1;
    final off = ((own.$1 - r.$1 + 540) % 360 - 180).abs();
    return off <= 90 ? own.$1 : null;
  }
  return r != null && r.$2 >= 0.6 ? r.$1 : null;
}

double _bearing(TrackPoint a, TrackPoint b) =>
    math.atan2((b.lon - a.lon) * math.cos(a.lat * math.pi / 180), b.lat - a.lat) * 180 / math.pi % 360;

/// How much cloud, 0 to 100. High cloud counts for less than half: it's thin,
/// and the record has more of it than anyone on the water would notice.
double? _cloud(HourlySeries s, int t) {
  final l = s.at('cloud_cover_low', t), m = s.at('cloud_cover_mid', t), h = s.at('cloud_cover_high', t);
  if (l == null || m == null || h == null) return null;
  return 100 * (1 - (1 - l / 100) * (1 - m / 100) * (1 - 0.4 * h / 100));
}

String _sky(double cloud) => switch (cloud) {
      < 10 => 'clear',
      < 30 => 'mostly clear',
      < 60 => 'some cloud',
      < 85 => 'mostly cloudy',
      _ => 'grey',
    };

/// The chop where the boat was, from the wind and the open water upwind of it
/// (Young and Verhagen, 1996, for water deep enough not to matter, as it was at
/// Bemm). Null where the map runs out before the shore does, such as at sea.
String? _chop(List<TrackPoint> p, Map<int, double> kmh, double from, Shore shore) {
  final cm = <double>[];
  var i = 0;
  for (final e in kmh.entries) {
    while (i + 1 < p.length && p[i + 1].t <= e.key) {
      i++;
    }
    if (p.isEmpty) return null;
    if (!((shore(p[i].lat, p[i].lon) ?? -1) > 0)) continue; // at the ramp
    final open = [for (final off in const [-20, -10, 0, 10, 20]) _openWater(p[i], from + off, shore)];
    if (open.any((m) => m == null)) continue;
    final u = e.value / 3.6, m = _mean(open.map((m) => m!));
    if (u < 0.5) {
      cm.add(0);
      continue;
    }
    final b = 3.13e-3 * math.pow(9.81 * m / (u * u), 0.57);
    final tanh = (math.exp(2 * b) - 1) / (math.exp(2 * b) + 1);
    cm.add(400 * math.sqrt(3.64e-3 * math.pow(tanh, 1.74)) * u * u / 9.81);
  }
  // most of the session, or it isn't what the session was like
  if (cm.isEmpty || cm.length * 2 < kmh.length) return null;
  cm.sort();
  return switch (cm[cm.length ~/ 2]) {
    < 5 => 'ripples',
    < 15 => 'small chop',
    < 30 => 'choppy',
    _ => 'rough',
  };
}

/// Metres of water from [a] towards [deg] before land. A sand bar or a reed
/// bed under 50 m across doesn't count as land.
double? _openWater(TrackPoint a, double deg, Shore shore) {
  final n = math.cos(deg * math.pi / 180) / 111320;
  final e = math.sin(deg * math.pi / 180) / (111320 * math.cos(a.lat * math.pi / 180));
  var wet = 0.0;
  for (var m = _fetchStepM; m <= _fetchMaxM; m += _fetchStepM) {
    final s = shore(a.lat + n * m, a.lon + e * m);
    if (s == null) return null;
    if (s > 0) wet = m;
    if (m - wet >= 50) return wet;
  }
  return wet;
}
