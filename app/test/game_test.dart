// The fishing game's rules (lib/core/game.dart) against the cases shared with
// the logger's tests (test-data/game_cases.txt, test/test_game).

import 'dart:io';

import 'package:catch_log/core/game.dart';
import 'package:flutter_test/flutter_test.dart';

File _cases() {
  for (final p in ['../test-data/game_cases.txt', 'test-data/game_cases.txt']) {
    final f = File(p);
    if (f.existsSync()) return f;
  }
  throw StateError('test-data/game_cases.txt not found');
}

void main() {
  test('the shared cases score the same as on the logger', () {
    var name = '';
    var catches = <GameCatch>[];
    var anglers = 2;
    var over = false;
    String? expected;
    var cases = 0;

    for (final raw in _cases().readAsLinesSync()) {
      final line = raw.trimRight();
      if (line.startsWith('case ')) {
        name = line.substring(5);
        catches = [];
        expected = null;
      } else if (line.startsWith('session ')) {
        final kv = {for (final p in line.substring(8).split(' ')) p.split('=')[0]: p.split('=')[1]};
        anglers = int.parse(kv['anglers']!);
        over = kv['over'] == '1';
      } else if (line.startsWith('c ')) {
        final f = line.split(' ');
        final fix = f.indexOf('fix'), d = f.indexOf('d');
        catches.add(GameCatch(
          angler: int.parse(f[1]),
          undone: f.contains('u'),
          drift: d > 0 ? int.parse(f[d + 1]) : 0,
          lat: fix > 0 ? double.parse(f[fix + 1]) : null,
          lon: fix > 0 ? double.parse(f[fix + 2]) : null,
        ));
      } else if (line.startsWith('expect ')) {
        expected = line.substring(7);
      } else if (line == 'end') {
        final got = scoreSession(catches, anglers: anglers, over: over);
        expect(got.isEmpty ? 'none' : got.join(' '), expected, reason: name);
        cases++;
      }
    }
    expect(cases, greaterThan(5));
  });

  test('drifts split at a minute of motoring, as on the logger', () {
    // The logger's test_drifts, as track points and catch times.
    final track = <(int, double?)>[(1000, 1.2), (1010, 14), (1040, 14), (1050, 0.8), (1100, 16), (1130, 16),
      (1160, 15), (1170, 1.0)];
    expect(assignDrifts(track, [990, 1005, 1055, 1175, 1180]), [1, 1, 1, 2, 2]);
  });

  test('distance: 0.005 degrees of latitude is about 556 m', () {
    expect(distanceM(-37.760, 148.98, -37.765, 148.98), closeTo(556, 2));
  });

  test('the sun matches the logger for Sydney on 7 Dec 2025', () {
    // 05:39 and 19:59 AEDT by the almanac; the logger's test allows 5 minutes.
    final s = gameSunTimes(1765072800, -33.87, 151.21)!;
    const aedt = 11 * 3600, midnight = 1765065600 - aedt;
    expect((s.rise - (midnight + 5 * 3600 + 39 * 60)).abs(), lessThan(300));
    expect((s.set - (midnight + 19 * 3600 + 59 * 60)).abs(), lessThan(300));
  });
}
