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

  // Logged each second, and every six seconds as the old logger did.
  for (final every in [1, 6]) {
    test('dots thin out by level and never pile up, a fix every $every s', () {
      // a straight run at 7 m a second, then sitting still
      final t0 = DateTime.utc(2026, 12, 28);
      TrackPoint at(int s) =>
          TrackPoint(time: t0.add(Duration(seconds: s)), lat: -37.6 + (s < 600 ? s : 600) * 7 / 111320, lon: 149.5);
      final pts = [for (var s = 0; s <= 900; s += every) at(s)];
      final dots = trackDots(pts, List.filled(pts.length, false), 10);
      expect(dots.last.t, lessThanOrEqualTo(t0.millisecondsSinceEpoch + 600000)); // none while still
      for (final l in [0, 2, 4]) {
        final shown = [for (final d in dots) if (d.level >= l) d];
        expect(shown.length, 4200 ~/ (10 << l) + 1);
        for (var k = 1; k < shown.length; k++) {
          expect((shown[k].lat - shown[k - 1].lat) * 111320, closeTo(10.0 * (1 << l), .1));
        }
      }
    });
  }

  test('a drift has no dots', () {
    final t0 = DateTime.utc(2026, 12, 28);
    final pts = [
      for (var s = 0; s < 100; s++) TrackPoint(time: t0.add(Duration(seconds: s)), lat: -37.6 + s * 7 / 111320, lon: 149.5)
    ];
    final dots = trackDots(pts, [for (var s = 0; s < 100; s++) s > 40 && s <= 60], 10);
    int sec(TrackDot d) => (d.t - t0.millisecondsSinceEpoch) ~/ 1000;
    expect(dots.where((d) => sec(d) >= 41 && sec(d) < 60), isEmpty);
    expect(dots.where((d) => sec(d) >= 60), isNotEmpty);
  });
}
