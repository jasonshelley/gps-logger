import 'dart:convert';
import 'dart:io';

import 'package:catch_log/core/crc32.dart';
import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/my_maps.dart';
import 'package:catch_log/data/database.dart';
import 'package:catch_log/data/repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/my_map.dart';

void main() {
  sqfliteFfiInit();
  late Repository repo;
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('catchlog');
    final db = await openAppDatabase(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    repo = Repository(db, logDir: Directory('${tmp.path}/logs'));
  });
  tearDown(() async {
    await repo.db.close();
    await tmp.delete(recursive: true);
  });

  OldTrip map() => parseMyMap(madeUpMap, mid: 'abc_1-2');

  test('reads the map id from edit, viewer and share links only', () {
    expect(myMapsId(' https://www.google.com/maps/d/u/0/edit?hl=en&mid=1gT_x-9&ll=-37.7%2C148.9&z=13 '), '1gT_x-9');
    expect(myMapsId('https://www.google.com/maps/d/viewer?mid=1gT'), '1gT');
    expect(myMapsId('https://www.google.com/maps/@-37,148,13z'), isNull);
    expect(myMapsId('https://google.com.evil.test/maps/d/edit?mid=1gT'), isNull);
    expect(myMapsId('hello'), isNull);
  });

  test("reads Google's dates", () {
    expect(parseMyMapsDate('Saturday, February 25, 2023, 5:40 PM AEDT'), DateTime.utc(2023, 2, 25, 6, 40));
    expect(parseMyMapsDate('Sunday, July 2, 2023, 12:05 AM AEST'), DateTime.utc(2023, 7, 1, 14, 5));
    expect(parseMyMapsDate('Sunday, July 2, 2023, 12:05\u202fPM GMT+5:30'), DateTime.utc(2023, 7, 2, 6, 35));
    expect(parseMyMapsDate('no date here'), isNull);
  });

  test('a map becomes tracks and catches with estimated times', () {
    final m = map();
    expect(m.title, 'Made-up Day');
    expect(m.catchesByAngler, {'Jase': 2, 'Matt': 1});
    final log = parseLogCsv(latin1.decode(m.toCsv()));
    expect(log.badLines, 0);
    expect(log.points, hasLength(22));
    expect(log.points.first.time, DateTime.utc(2023, 2, 25, 6, 40));
    // The second track starts the second the first one ends, but no time repeats.
    expect(log.points.map((p) => p.t).toSet(), hasLength(22));
    for (var i = 1; i < log.points.length; i++) {
      expect(log.points[i].t, greaterThan(log.points[i - 1].t));
    }
    // A pin beside point 5 of 11, half way through its 10 minutes. The second
    // pin on the same spot comes a second later.
    final jase = [for (final c in log.catches) if (c.angler == 'Jase') c.time];
    expect(jase, [DateTime.utc(2023, 2, 25, 6, 45), DateTime.utc(2023, 2, 25, 6, 45, 1)]);
    // Matt's pin is in the second layer, so it takes that track's time.
    expect(log.catches.last.time, DateTime.utc(2023, 2, 25, 6, 55));
  });

  test("a map made from the old logger's files gets the right date", () {
    // Its clock was a day out till 11 am, so a morning came in as the next evening.
    final m = parseMyMap(madeUpMap.replaceAll('track.gpx', 'track20230224064028.367.gpx'), mid: 'x');
    expect(m.start, oldLoggerTime(DateTime.utc(2023, 2, 25, 6, 40), (-37.0, 149.0)));
  });

  test('says why a map cannot be used', () {
    String why(String kml) {
      try {
        parseMyMap(kml, mid: 'x');
      } on MyMapsException catch (e) {
        return e.message;
      }
      return '';
    }

    expect(why('<kml'), contains("Couldn't read"));
    expect(why('<kml><Document><name>x</name></Document></kml>'), contains('no tracks'));
    expect(why(madeUpMap.replaceAll('Duration:', '')), contains('no date or time'));
  });

  test('a private map asks for it to be shared', () async {
    final client = MockClient((_) async => http.Response('<html>Sign in</html>', 200));
    await expectLater(fetchMyMap(client, 'x'), throwsA(isA<MyMapsException>()));
    final ok = MockClient((r) async {
      expect(r.url.toString(), 'https://www.google.com/maps/d/kml?mid=x&forcekml=1');
      return http.Response.bytes(utf8.encode(madeUpMap), 200);
    });
    expect((await fetchMyMap(ok, 'x')).pointCount, 22);
  });

  test('adding and removing one leaves real trips alone', () async {
    final bytes = File('test/fixtures/gps20261108.csv').readAsBytesSync();
    await repo.importLog('gps20261108.csv', bytes, Crc32.of(bytes));
    final real = (await repo.trips()).single;
    final meter = await repo.meter();
    final synced = await repo.lastSync();

    final r = await repo.addOldTrip(map());
    expect(r.newPoints, 22);
    expect(r.newCatches, 3);
    expect(r.tripIds, hasLength(1));
    final trips = await repo.trips();
    expect([for (final t in trips) t.old], [false, true]);
    expect((await repo.trip(r.tripIds.single))!.old, isTrue);
    expect(trips.last.stats.distanceM, greaterThan(1000));
    // Never reset, the trip meter says "Since the first trip", so it counts this one too.
    final all = await repo.totals();
    final m = await repo.meter();
    expect((m.trips, m.catches, m.distanceM), (all.trips, all.catches, all.distanceM));
    expect(m.catches, meter.catches + 3);
    expect((await repo.meterGame(['Jase', 'Matt'], fromHome: false)).fish.reduce((a, b) => a + b), all.catches);
    // From before any reset, so after one it's out.
    await repo.resetMeter(at: real.stats.start.subtract(const Duration(days: 1)));
    final since = await repo.meter();
    expect((since.trips, since.catches, since.distanceM), (meter.trips, meter.catches, meter.distanceM));
    expect((await repo.totals()).catches, meter.catches + 3);
    expect(await repo.lastSync(), synced);

    final listed = (await repo.oldTrips()).single;
    expect((listed.mid, listed.title, listed.start!.toUtc().millisecondsSinceEpoch), ('abc_1-2', 'Made-up Day', DateTime.utc(2023, 2, 25, 6, 40).millisecondsSinceEpoch));
    expect(trips.last.source, OldSource.myMaps);

    await repo.removeSamples(); // Demo off doesn't take it
    expect(await repo.oldTrips(), hasLength(1));
    await repo.removeOldTrip(listed.fileId);
    expect(await repo.oldTrips(), isEmpty);
    final after = (await repo.trips()).single;
    expect((after.id, after.stats.pointCount, after.stats.totalCatches),
        (real.id, real.stats.pointCount, real.stats.totalCatches));
  });

  test('the date can be moved, but not onto another trip', () async {
    await repo.addOldTrip(map(), shift: const Duration(days: -1));
    expect((await repo.trips()).single.stats.startMs, DateTime.utc(2023, 2, 24, 6, 40).millisecondsSinceEpoch);
    final other = parseMyMap(madeUpMap.replaceAll('149.0,', '149.0001,'), mid: 'other');
    await expectLater(repo.addOldTrip(other, shift: const Duration(days: -1)), throwsA(isA<MyMapsException>()));
    await repo.addOldTrip(other);
    expect(await repo.trips(), hasLength(2));
  });

  final morning = DateTime.utc(2023, 2, 25, 6, 40, 36);

  test('GPX files keep their own times, speeds and headings, and join up', () {
    final trips = parseGpx([
      ('b.gpx', madeUpGpx(morning.add(const Duration(seconds: 66)), lat: -37.01, pins: {'Matt': 3})),
      ('empty.gpx', '\ufeff<gpx xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg></trkseg></trk></gpx>'),
      ('Day 5.gpx', madeUpGpx(morning, pins: {'Jase': 7})),
      ('later.gpx', madeUpGpx(morning.add(const Duration(hours: 8)))),
    ]);
    expect([for (final t in trips) (t.title, t.pointCount, t.fromGpx)], [('Day 5', 22, true), ('later', 11, true)]);
    final log = parseLogCsv(latin1.decode(trips.first.toCsv()));
    expect(log.badLines, 0);
    expect(log.points.first.time, morning);
    expect(log.points[7].time, morning.add(const Duration(seconds: 42)));
    expect((log.points[7].speedKmh, log.points[7].courseDeg, log.points.first.courseDeg), (7, 90, null));
    // Each pin gets the time of the point it was dropped on.
    expect([for (final c in log.catches) (c.angler, c.time)], [
      ('Jase', morning.add(const Duration(seconds: 42))),
      ('Matt', morning.add(const Duration(seconds: 66 + 18))),
    ]);
  });

  test('pins dropped without a GPS fix are left out and counted', () {
    final gpx = madeUpGpx(morning, pins: {'Jase': 7}).replaceFirst('<trk>', '<wpt lat="0" lon="0"><name>Matt</name></wpt><trk>');
    final t = parseGpx([('a.gpx', gpx)]).single;
    expect(t.catchesByAngler, {'Jase': 1});
    expect(t.lostPins, 1);
  });

  test('says why GPX files cannot be used', () {
    Matcher says(String text) => throwsA(isA<MyMapsException>().having((e) => e.message, 'message', contains(text)));
    expect(() => parseGpx([('a.jpg', 'xx')]), says("Couldn't read a.jpg"));
    expect(() => parseGpx([('a.kml', '<kml/>')]), says("isn't a GPX file"));
    expect(() => parseGpx([('a.gpx', '<gpx/>')]), says('no tracks'));
    expect(() => parseGpx([('a.gpx', madeUpGpx(morning).replaceAll(RegExp('<time>.*?</time>'), ''))]), says('no times'));
  });

  test("a map's GPX files replace it, and re-adding moves it, without a duplicate", () async {
    await repo.addOldTrip(map(), shift: const Duration(days: -1));
    final gpx = parseGpx([('Day 5.gpx', madeUpGpx(morning, pins: {'Jase': 7}))]).single;
    expect((await repo.sameOldTrip(gpx))!.title, 'Made-up Day');
    await repo.addOldTrip(gpx, shift: const Duration(days: -1));
    var trip = (await repo.trips()).single;
    expect((trip.source, trip.stats.pointCount, trip.stats.startMs),
        (OldSource.gpx, 11, morning.subtract(const Duration(days: 1)).millisecondsSinceEpoch));
    await repo.addOldTrip(gpx);
    trip = (await repo.trips()).single;
    expect(trip.stats.startMs, morning.millisecondsSinceEpoch);
    expect((await repo.oldTrips()).single.title, 'Day 5');
    expect((await repo.totals()).catches, 1);

    // Another trip in the way: refused, and the copy already here stays.
    await repo.addOldTrip(parseGpx([('x.gpx', madeUpGpx(morning.add(const Duration(days: 2)), lon: 150))]).single);
    await expectLater(repo.addOldTrip(gpx, shift: const Duration(days: 2)), throwsA(isA<MyMapsException>()));
    expect(await repo.trips(), hasLength(2));
  });

  test("the old logger's clock is put right: local time, a day late until midnight UTC", () {
    // Its label for a local time: that time marked UTC, a day on before 11 am (10 am outside daylight saving).
    // The clock at Bemm River, whatever the phone's zone.
    const bemm = (-37.76, 148.96);
    bool summer(DateTime t) => t.month < 4;
    DateTime label(DateTime local) {
      final early = Duration(hours: local.hour, minutes: local.minute) < const Duration(hours: 10) + (summer(local) ? const Duration(hours: 1) : Duration.zero);
      return DateTime.utc(local.year, local.month, local.day + (early ? 1 : 0), local.hour, local.minute, local.second);
    }

    for (final local in [
      DateTime(2023, 2, 24, 6, 40, 36), DateTime(2023, 2, 24, 14, 46), DateTime(2023, 3, 4, 10, 59, 54), //
      DateTime(2023, 3, 4, 11), DateTime(2023, 7, 1, 9, 59), DateTime(2023, 7, 1, 10),
    ]) {
      final utc = DateTime.utc(local.year, local.month, local.day, local.hour - (summer(local) ? 11 : 10), local.minute, local.second);
      expect(oldLoggerTime(label(local), bemm), utc, reason: '$local');
    }
    // Only for its own files.
    final file = madeUpGpx(DateTime.utc(2023, 2, 24, 23, 0));
    expect(parseGpx([('a.gpx', file)]).single.start, DateTime.utc(2023, 2, 24, 23, 0));
    final old = file.replaceFirst('<trk>', '<name>JPI4 Track</name><trk>');
    expect(parseGpx([('a.gpx', old)]).single.start, oldLoggerTime(DateTime.utc(2023, 2, 24, 23, 0), bemm));
  });
}
