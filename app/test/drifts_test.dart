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
}
