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
    var anglers = 2, base = 0;
    DateTime? start;
    var fromHome = false, over = false;
    String? expected;
    var cases = 0;
    DateTime at(int s) => DateTime.fromMillisecondsSinceEpoch(s * 1000, isUtc: true);

    for (final raw in _cases().readAsLinesSync()) {
      final line = raw.trimRight();
      if (line.startsWith('case ')) {
        name = line.substring(5);
        catches = [];
        expected = null;
      } else if (line.startsWith('trip ')) {
        final kv = {for (final p in line.substring(5).split(' ')) p.split('=')[0]: p.split('=')[1]};
        anglers = int.parse(kv['anglers']!);
        base = int.parse(kv['base']!);
        start = kv['start'] == '-' ? null : at(base + int.parse(kv['start']!) * 60);
        fromHome = kv['home'] == '1';
        over = kv['over'] == '1';
      } else if (line.startsWith('c ')) {
        final f = line.split(' ');
        final fix = f.indexOf('fix');
        catches.add(GameCatch(
          time: f[1] == '-' ? null : at(base + int.parse(f[1]) * 60),
          angler: int.parse(f[2]),
          undone: f.length > 3 && f[3] == 'u',
          lat: fix > 0 ? double.parse(f[fix + 1]) : null,
          lon: fix > 0 ? double.parse(f[fix + 2]) : null,
        ));
      } else if (line.startsWith('expect ')) {
        expected = line.substring(7);
      } else if (line == 'end') {
        final got = scoreTrip(catches, anglers: anglers, start: start, fromHome: fromHome, over: over);
        expect(got.isEmpty ? 'none' : got.join(' '), expected, reason: name);
        cases++;
      }
    }
    expect(cases, greaterThan(5));
  });

  test('totals add up each angler\'s points', () {
    final t = gameTotals(const [
      GameAward(GameKind.firstBlood, 0, 0),
      GameAward(GameKind.doubleHookup, 1, 1),
      GameAward(GameKind.doubleHookup, 0, 1),
    ], 2);
    expect(t, [45, 20]);
  });

  test('the sun matches the logger for Sydney on 7 Dec 2025', () {
    // 05:39 and 19:59 AEDT by the almanac; the logger's test allows 5 minutes.
    final s = gameSunTimes(1765072800, -33.87, 151.21)!;
    const aedt = 11 * 3600, midnight = 1765065600 - aedt;
    expect((s.rise - (midnight + 5 * 3600 + 39 * 60)).abs(), lessThan(300));
    expect((s.set - (midnight + 19 * 3600 + 59 * 60)).abs(), lessThan(300));
  });
}
