import 'package:catch_log/core/battery_sets.dart';
import 'package:flutter_test/flutter_test.dart';

final _day = DateTime.utc(2026, 12, 11, 10);

/// A reading a minute for [minutes], the voltage falling evenly from [from] to [to].
List<BatteryReading> run(int boot, int minutes, int from, int to,
        {String source = 'battery', int backlight = 15, DateTime? at, bool transfer = false, int fromMinute = 0}) =>
    [
      for (var i = 0; i <= minutes; i++)
        (
          boot: boot,
          uptimeMs: 1000 + (fromMinute + i) * 60000,
          time: at?.add(Duration(minutes: fromMinute + i)),
          millivolts: from + ((to - from) * i / minutes).round(),
          source: source,
          backlightPct: backlight,
          transfer: transfer,
        ),
    ];

void main() {
  test('the percentage matches the logger\'s curve', () {
    expect(percentFromMillivolts(4200), 100);
    expect(percentFromMillivolts(3868), 51);
    expect(percentFromMillivolts(3987), closeTo(75.5, 0.1));
    expect(percentFromMillivolts(3000), 0);
  });

  test('one set across restarts: hours add up, off time and recovery don\'t count', () {
    final sets = batterySets([
      ...run(1, 180, 4180, 4010, at: _day),
      ...run(2, 120, 4030, 3964, at: _day.add(const Duration(days: 2))),
    ]);
    final s = sets.single;
    expect(s.on, const Duration(hours: 5));
    expect(s.first, _day);
    expect(s.last, _day.add(const Duration(days: 2, hours: 2)));
    expect(s.percent, closeTo(71, 1));
    expect(s.percentPerHour, closeTo(29 / 5, 0.3));
    for (var i = 1; i < s.curve.length; i++) {
      expect(s.curve[i].percent, lessThanOrEqualTo(s.curve[i - 1].percent));
      expect(s.curve[i].hours, greaterThan(s.curve[i - 1].hours));
    }
  });

  test('new sets: swapped while off, topped up on a charger, full', () {
    expect(batterySets([...run(1, 60, 3700, 3650), ...run(2, 60, 4170, 4150)]), hasLength(2));
    // 71% to about 80%: only a charger explains it.
    expect(batterySets([...run(1, 60, 4000, 3964), ...run(2, 60, 4010, 4000)]), hasLength(1));
    expect(
        batterySets([
          ...run(1, 60, 4000, 3964),
          ...run(1, 5, 5000, 5000, source: 'external').map((r) => (
                boot: 1, uptimeMs: r.uptimeMs + 4000000, time: null, //
                millivolts: r.millivolts, source: r.source, backlightPct: 15, transfer: false)),
          ...run(2, 60, 4010, 4000),
        ]),
        hasLength(2));
    expect(batterySets([...run(1, 60, 4072, 4060), ...run(2, 60, 4180, 4170)]), hasLength(2));
  });

  test('a new set that starts with the screen bright counts from its start', () {
    final sets = batterySets([
      ...run(1, 60, 3700, 3650),
      ...run(2, 20, 4120, 4110, backlight: 90),
      ...run(3, 60, 4170, 4150),
    ]);
    expect(sets, hasLength(2));
    expect(sets.last.on, const Duration(minutes: 80));
  });

  test('cells tried for a moment are left out, unless they\'re the latest', () {
    final tried = [...run(1, 60, 3500, 3450), ...run(2, 4, 3737, 3737)];
    expect(batterySets(tried), hasLength(2));
    final sets = batterySets([...tried, ...run(3, 60, 4180, 4170)]);
    expect(sets, hasLength(2));
    expect(sets.first.on, const Duration(hours: 1));
  });

  test('one dip isn\'t a fall in charge', () {
    final r = run(1, 60, 4010, 4010);
    r[30] = (boot: 1, uptimeMs: r[30].uptimeMs, time: null, millivolts: 3700, source: 'battery', backlightPct: 15, transfer: false);
    expect(batterySets(r).single.percent, 80);
  });

  test('waiting in Transfer mode with the screen dim isn\'t a fall in charge', () {
    final s = batterySets([
      ...run(1, 120, 4100, 4080),
      ...run(1, 10, 4020, 4020, transfer: true, fromMinute: 121),
      ...run(2, 120, 4078, 4060),
    ], updates: [(boot: 1, uptimeMs: 130 * 60000)]).single;
    expect(s.updates.single, closeTo(130 / 60, 0.02));
    expect(s.updateCost.percent, lessThan(1));
    expect(s.percent, closeTo(percentFromMillivolts(4060), 0.5));
  });

  test('a dip that recovers isn\'t a fall in charge, even a long one', () {
    final s = batterySets([
      ...run(1, 200, 4010, 4010),
      ...run(2, 20, 3950, 3950),
      ...run(3, 200, 4010, 3990),
    ]).single;
    expect(s.percent, greaterThan(76));
  });

  test('what updates really take is counted once and kept out of the rate', () {
    final readings = [
      ...run(1, 300, 4072, 4010), // 90% to 80% in 5 h
      ...run(1, 8, 3990, 3980, transfer: true, backlight: 90, fromMinute: 301),
      ...run(2, 2, 3964, 3964, backlight: 90),
      ...run(3, 300, 3964, 3907), // 71% to 61% in 5 h
    ];
    final ups = [(boot: 1, uptimeMs: 308 * 60000), (boot: 2, uptimeMs: 100000), (boot: 9, uptimeMs: 1)];
    final s = batterySets(readings, updates: ups).single;
    expect(s.updates, hasLength(2));
    expect(s.updateCost.percent, closeTo(9, 0.6));
    expect(s.percentPerHour, closeTo(2, 0.1));
    expect(batterySets(readings).single.percentPerHour, greaterThan(2.7));
  });

  test('with no GPS time at first, the date is marked late', () {
    final s = batterySets([...run(1, 30, 4180, 4175), ...run(2, 30, 4175, 4170, at: _day)]).single;
    expect(s.first, _day);
    expect(s.firstIsLate, isTrue);
    expect(batterySets([]), isEmpty);
    // Readings that begin part way through a charge (after Start fresh, say).
    expect(batterySets(run(1, 30, 3964, 3950, at: _day)).single.firstIsLate, isTrue);
    expect(batterySets(run(1, 30, 4180, 4170, at: _day)).single.firstIsLate, isFalse);
  });
}
