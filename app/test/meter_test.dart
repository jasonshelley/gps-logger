import 'dart:io';

import 'package:catch_log/core/crc32.dart';
import 'package:catch_log/data/database.dart';
import 'package:catch_log/data/repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';


void main() {
  sqfliteFfiInit();
  late Repository repo;
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('catchlog');
    final db = await openAppDatabase(factory: databaseFactoryFfi, path: '${tmp.path}/catch_log.db');
    repo = Repository(db, logDir: Directory('${tmp.path}/logs'));
  });
  tearDown(() async {
    await repo.db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> import(String name) {
    final bytes = File('test/fixtures/$name').readAsBytesSync();
    return repo.importLog(name, bytes, Crc32.of(bytes));
  }

  group('trip meter on the phone', () {
    test('never reset: counts every trip, like the totals', () async {
      await import('gps20261108.csv');
      await import('gps20261110.csv');
      final m = await repo.meter();
      final all = await repo.totals();
      expect(await repo.meterResetAt(), isNull);
      expect(m.trips, 3);
      expect(m.distanceM, closeTo(all.distanceM, 0.001));
      expect(m.onWater, all.onWater);
      expect(m.catchesByAngler, all.catchesByAngler);
    });

    test('distance and time follow the movement rule, not the trip span', () async {
      await import('gps20261108.csv');
      final trip = (await repo.trips()).single;
      final m = await repo.meter();
      // python tools/metrics.py app/test/fixtures/gps20261108.csv
      expect(m.distanceM.round(), 8507);
      expect(m.onWater.inSeconds, 11395);
      // The span includes a 20-minute gap with the logger off, and the stops
      // before the first move and after the last.
      expect(m.onWater, lessThan(trip.stats.duration - const Duration(minutes: 20)));
    });

    test('reset after everything reads zero', () async {
      await import('gps20261108.csv');
      await repo.resetMeter(at: DateTime.utc(2026, 11, 20));
      final m = await repo.meter();
      expect(m.trips, 0);
      expect(m.catches, 0);
      expect(m.distanceM, 0);
      expect(m.onWater, Duration.zero);
    });

    test('reset between trips counts only the later ones', () async {
      await import('gps20261108.csv');
      await import('gps20261110.csv');
      final cut = DateTime.utc(2026, 11, 9);
      await repo.resetMeter(at: cut);
      final later = (await repo.trips()).where((t) => t.stats.startMs >= cut.millisecondsSinceEpoch);
      final m = await repo.meter();
      expect(m.trips, 2);
      expect(m.distanceM, closeTo(later.fold<double>(0, (a, t) => a + t.stats.distanceM), 0.001));
      expect(m.catches, later.fold<int>(0, (a, t) => a + t.stats.totalCatches));
    });

    test('reset during a trip counts that trip from the reset on', () async {
      await import('gps20261108.csv');
      final trip = (await repo.trips()).single;
      // Catches after 20:00 UTC: Jase 20:09, 21:38, 21:53; Matt 21:03, 22:24.
      await repo.resetMeter(at: DateTime.utc(2026, 11, 7, 20));
      final m = await repo.meter();
      expect(m.trips, 1);
      expect(m.catchesByAngler, {'Jase': 3, 'Matt': 2});
      expect(m.distanceM, lessThan(trip.stats.distanceM));
      // meter_for([...gps20261108.csv], 2026-11-07T20:00:00Z) in tools/metrics.py.
      expect(m.distanceM.round(), 4568);
      expect(m.onWater.inSeconds, 5865);
    });

    test('totals include catches with no time; the meter can\'t place them', () async {
      await import('gps20261108.csv');
      await import('gpsnodate.csv');
      final all = await repo.totals();
      final m = await repo.meter();
      expect(all.catches, 9);
      expect(m.catches, 7);
    });

    test('a reset is rounded to the second', () async {
      var notified = 0;
      repo.addListener(() => notified++);
      final at = await repo.resetMeter(at: DateTime.utc(2026, 11, 11, 5, 6, 7, 890));
      expect(at, DateTime.utc(2026, 11, 11, 5, 6, 7));
      expect(await repo.meterResetAt(), at);
      expect(notified, 1);
    });
  });

  Future<Repository> downgrade(int version, Future<void> Function(Database db) undo) async {
    await undo(repo.db);
    await repo.db.setVersion(version);
    await repo.db.close();
    final db = await openAppDatabase(factory: databaseFactoryFfi, path: '${tmp.path}/catch_log.db');
    expect(await db.getVersion(), schemaVersion);
    return Repository(db, logDir: Directory('${tmp.path}/logs'));
  }

  test('a version 1 database is upgraded: settings added, trips recomputed', () async {
    await import('gps20261108.csv');
    final before = (await repo.trips()).single.stats;
    expect(before.waterS, greaterThan(0));
    repo = await downgrade(1, (db) async {
      await db.execute('DROP TABLE settings');
      await db.execute('ALTER TABLE trips DROP COLUMN water_s');
    });
    expect((await repo.trips()).single.stats.waterS, 0); // not filled in yet
    var notified = 0;
    repo.addListener(() => notified++);
    await repo.upgradeTrips();
    expect((await repo.trips()).single.stats.waterS, before.waterS);
    expect(notified, 1);
    await repo.upgradeTrips(); // nothing left to do
    expect(notified, 1);
    await repo.resetMeter(at: DateTime.utc(2026, 11, 11));
    expect(await repo.meterResetAt(), DateTime.utc(2026, 11, 11));
  });

  test('a version 2 database is upgraded: old-rule distances replaced, the meter kept', () async {
    await import('gps20261108.csv');
    final want = (await repo.trips()).single.stats;
    await repo.resetMeter(at: DateTime.utc(2026, 11, 7, 20));
    repo = await downgrade(2, (db) async {
      // What version 2 stored: no water_s, and a distance with jitter in it.
      await db.execute('ALTER TABLE trips DROP COLUMN water_s');
      await db.execute('ALTER TABLE trips ADD COLUMN logged_s INTEGER');
      await db.execute('UPDATE trips SET logged_s = 9999, distance_m = distance_m + 3231');
    });
    await repo.upgradeTrips();
    final got = (await repo.trips()).single.stats;
    expect(got.distanceM, want.distanceM);
    expect(got.waterS, want.waterS);
    expect(await repo.meterResetAt(), DateTime.utc(2026, 11, 7, 20));
  });
}
