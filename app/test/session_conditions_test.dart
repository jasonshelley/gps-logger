import 'dart:convert';
import 'dart:math' as math;

import 'package:catch_log/core/conditions.dart';
import 'package:catch_log/core/drifts.dart';
import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/session_conditions.dart';
import 'package:catch_log/core/ways.dart';
import 'package:flutter_test/flutter_test.dart';

/// A made-up lake, with a boat drifting on it.
void main() {
  final t0 = DateTime.utc(2027, 1, 2, 20).millisecondsSinceEpoch;
  const lat = -37.0, lon = 149.0, min = 60000;

  HourlySeries weather({double kmh = 20, List<double>? kmhs, num from = 45, List<num>? froms, num low = 0, num mid = 0, num high = 0, bool cloud = true}) =>
      HourlySeries.fromJson(jsonEncode({
        'hourly': {
          'time': [for (var i = 0; i < 5; i++) t0 ~/ 1000 + i * 3600],
          'wind_speed_10m': [for (var i = 0; i < 5; i++) (kmhs?[i] ?? kmh) / 1.852],
          'wind_direction_10m': froms ?? List.filled(5, from),
          if (cloud) ...{
            'cloud_cover_low': List.filled(5, low),
            'cloud_cover_mid': List.filled(5, mid),
            'cloud_cover_high': List.filled(5, high),
          }
        }
      }))!;

  /// Drifts of 10 minutes and 200 m, each with the wind from one of [froms].
  (List<TrackPoint>, List<Drift>) drifting(List<double> froms) {
    final p = <TrackPoint>[], d = <Drift>[];
    for (final (n, f) in froms.indexed) {
      final i0 = p.length, a = (f + 180) * math.pi / 180;
      for (var k = 0; k <= 10; k++) {
        final m = 20.0 * k;
        p.add(TrackPoint(
            time: DateTime.fromMillisecondsSinceEpoch(t0 + (n * 20 + k) * min, isUtc: true),
            lat: lat + m * math.cos(a) / 111320,
            lon: lon + m * math.sin(a) / (111320 * math.cos(lat * math.pi / 180))));
      }
      d.add(Drift(i0, p.length - 1, p[i0].t, p.last.t));
    }
    return (p, d);
  }

  String? line(HourlySeries? w, {List<double> froms = const [], double? shoreM, List<Way> ways = const [], int hours = 2}) {
    final (p, d) = drifting(froms.isEmpty ? [45] : froms);
    double metres(double a, double b) => math.sqrt(math.pow((a - lat) * 111320, 2) + math.pow((b - lon) * 111320 * math.cos(lat * math.pi / 180), 2));
    return conditionsLine(
        weather: w,
        startMs: t0,
        endMs: t0 + hours * 60 * min,
        track: p,
        drifts: froms.isEmpty ? const [] : d,
        ways: ways,
        shore: shoreM == null ? null : (a, b) => metres(a, b) < shoreM ? 60 : -60);
  }

  test('wind, cloud and chop in one line', () {
    expect(line(weather(), shoreM: 1500), 'NE wind, about 20 km/h · clear · small chop');
  });

  test('nothing without a wind record, and no cloud where it was never asked for', () {
    expect(line(null), isNull);
    expect(line(weather(cloud: false)), 'NE wind, about 20 km/h');
  });

  test('three drifts that agree beat the record; two do not', () {
    expect(line(weather(from: 80), froms: [130, 140, 135]), startsWith('SE wind'));
    expect(line(weather(from: 80), froms: [130, 140]), startsWith('E wind'));
  });

  test('no direction when the drifts go against the wind, or it went round', () {
    expect(line(weather(from: 0), froms: [170, 180, 190]), startsWith('Wind, about'));
    expect(line(weather(froms: [0, 180, 0, 180, 0])), startsWith('Wind, about'));
  });

  test('drifts that disagree leave it to the record', () {
    expect(line(weather(from: 90), froms: [0, 120, 240]), startsWith('E wind'));
  });

  test('directions either side of north make north', () {
    expect(line(weather(froms: [350, 10, 350, 10, 350])), startsWith('N wind'));
  });

  test('a wind that changed is a range, and next to none is said so', () {
    expect(line(weather(kmhs: [10, 20, 30, 30, 30])), startsWith('NE wind, about 10 to 30 km/h'));
    expect(line(weather(kmh: 3), shoreM: 1500), 'Hardly any wind · clear · ripples');
  });

  test('thin high cloud counts for less than low cloud', () {
    expect(line(weather(high: 50)), endsWith('mostly clear'));
    expect(line(weather(low: 50)), endsWith('some cloud'));
    expect(line(weather(low: 100)), endsWith('grey'));
  });

  test('more open water and wind, more chop', () {
    expect(line(weather(kmh: 12), shoreM: 250), endsWith('ripples'));
    expect(line(weather(kmh: 40), shoreM: 1500), endsWith('choppy'));
    expect(line(weather(kmh: 40), shoreM: 5000), endsWith('rough'));
  });

  test('no chop where the map runs out before the shore, or on foot', () {
    final (p, _) = drifting([45]);
    expect(
        conditionsLine(
            weather: weather(), startMs: t0, endMs: t0 + 60 * min, track: p, drifts: const [], shore: (a, b) => (a - lat).abs() > 0.01 ? null : 60),
        'NE wind, about 20 km/h · clear');
    expect(line(weather(), shoreM: 1500, ways: [Way(t0, By.foot)]), 'NE wind, about 20 km/h · clear');
  });
}
