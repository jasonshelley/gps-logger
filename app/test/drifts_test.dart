import 'dart:convert';
import 'dart:io';

import 'package:catch_log/core/drifts.dart';
import 'package:catch_log/core/log_csv.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The sample trip from the replay page, with the drifts the page finds in it
  // (made by running the page's own prepare()), so the app and page agree.
  test('finds the same drifts as the replay page', () {
    final j = jsonDecode(File('test/fixtures/drifts_sample.json').readAsStringSync()) as Map<String, dynamic>;
    final start = j['start'] as int;
    final pts = [
      for (final p in j['pts'] as List)
        TrackPoint(
          time: DateTime.fromMillisecondsSinceEpoch((start + (p[0] as num).toInt()) * 1000, isUtc: true),
          lat: (p[1] as num).toDouble(),
          lon: (p[2] as num).toDouble(),
        )
    ];
    final catches = [for (final c in j['catches'] as List) (start + (c as num).toInt()) * 1000];
    final got = [for (final d in findDrifts(pts, catches)) [d.i0, d.i1]];
    expect(got, j['drifts']);
  });

  test('no drifts in a short track', () {
    expect(findDrifts(const [], const []), isEmpty);
  });

  test('dots thin out by level and never pile up', () {
    // a straight run at 1 fix/s, 7 m apart, then 60 s sitting still
    final t0 = DateTime.utc(2026, 12, 28);
    final pts = [
      for (var i = 0; i < 400; i++) TrackPoint(time: t0.add(Duration(seconds: i)), lat: -37.6 + i * 7 / 111320, lon: 149.5),
      for (var i = 0; i < 60; i++) TrackPoint(time: t0.add(Duration(seconds: 400 + i)), lat: -37.6 + 399 * 7 / 111320, lon: 149.5),
    ];
    final dots = trackDots(pts, List.filled(pts.length, false));
    expect(dots.where((d) => d.$1 >= 400), isEmpty); // nothing added while still
    for (final l in [0, 2, 4]) {
      final shown = [for (final d in dots) if (d.$2 >= l) pts[d.$1]];
      for (var k = 1; k < shown.length; k++) {
        final m = (shown[k].lat - shown[k - 1].lat) * 111320;
        expect(m, inInclusiveRange(dotStepM * (1 << l), dotStepM * (1 << l) * 2 + 7));
      }
    }
  });
}
