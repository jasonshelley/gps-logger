import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/trips.dart';
import 'package:catch_log/data/repository.dart';
import 'package:catch_log/data/session_photos.dart';
import 'package:catch_log/data/tv_review.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  // 3:11 to 5:12 pm on 23 Feb 2023, daylight saving time, at a made-up spot in Victoria.
  final start = DateTime.utc(2023, 2, 23, 4, 11);
  final stats = computeTripStats([
    for (var i = 0; i <= 121; i++)
      TrackPoint(time: start.add(Duration(minutes: i)), lat: -37.0 + i * 1e-4, lon: 145.0, speedKmh: 5, hdop: 1),
  ], const []);
  final trip = Trip(stats.startMs, stats);
  int at(int h, int m, {int year = 2023, int day = 23}) => DateTime.utc(year, 2, day, h - 11, m).millisecondsSinceEpoch;

  test('photos are found by when they were taken, however they reached the phone', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('CREATE TABLE files (_display_name TEXT, media_type INT, datetaken INT, date_added INT)');
    final moved = at(12, 0, year: 2026) ~/ 1000; // when an older phone's photos were copied across
    Future<void> add(String name, int? taken, int added, {int type = 1}) =>
        db.insert('files', {'_display_name': name, 'media_type': type, 'datetaken': taken, 'date_added': added});

    await add('fish.jpg', at(16, 0), at(16, 0) ~/ 1000);
    await add('carried over.jpg', at(16, 10), moved);
    await add('20230223_162000.jpg', null, moved); // Android couldn't date it
    await add('PXL_20230223_053000123.jpg', at(16, 30), moved); // named in UTC
    await add('sent by a mate.jpg', null, at(16, 40) ~/ 1000);
    await add('at the ramp.jpg', at(17, 40), moved); // within half an hour of the end

    await add('that morning.jpg', at(9, 0), at(9, 0) ~/ 1000);
    await add('20230223_090000.jpg', at(9, 0), moved);
    await add('that night.jpg', at(20, 0), moved);
    await add('next day.jpg', at(16, 0, day: 24), moved);
    // Jason's example: the same day and time of day, three years on
    await add('20260223_160000.jpg', at(16, 0, year: 2026), at(16, 0, year: 2026) ~/ 1000);
    await add('video.mp4', at(16, 0), at(16, 0) ~/ 1000, type: 3);

    Future<List<Object?>> found({required bool wholeDay}) async => [
          for (final r in await db.rawQuery('SELECT * FROM files WHERE ${galleryWhere(trip, wholeDay: wholeDay)}'))
            // as photo_manager reads it: the date added when there's no date taken
            if ((wholeDay ? photoOnDay : photoInSession)(
                galleryTakenMs(trip, r['_display_name'] as String,
                    (r['datetaken'] ?? (r['date_added']! as int) * 1000) as int),
                trip))
              r['_display_name']
        ];
    const during = [
      'fish.jpg', 'carried over.jpg', '20230223_162000.jpg', 'PXL_20230223_053000123.jpg', 'sent by a mate.jpg', 'at the ramp.jpg', //
    ];
    expect(await found(wholeDay: false), during);
    expect(await found(wholeDay: true), [...during, 'that morning.jpg', '20230223_090000.jpg', 'that night.jpg']);
    await db.close();
  });

  test('a photo goes with the session it was taken in, else the nearest that day', () {
    Trip run(int h, int m, int mins, {int day = 23}) {
      final s = computeTripStats([
        for (var i = 0; i <= mins; i++)
          TrackPoint(
              time: DateTime.fromMillisecondsSinceEpoch(at(h, m, day: day), isUtc: true).add(Duration(minutes: i)),
              lat: -37, lon: 145, speedKmh: 5, hdop: 1),
      ], const []);
      return Trip(s.startMs, s);
    }

    final morning = run(7, 21, 226), arvo = run(15, 11, 121), next = run(6, 40, 60, day: 24);
    Trip? of(int ms) => sessionFor(ms, [morning, arvo, next]);
    expect(of(at(8, 0)), same(morning));
    expect(of(at(0, 5)), same(morning));
    expect(of(at(12, 0)), same(morning));
    expect(of(at(14, 30)), same(arvo));
    expect(of(at(23, 59)), same(arvo));
    expect(of(at(0, 5, day: 24)), same(next));
    expect(of(at(12, 0, day: 22)), isNull);
    expect(of(at(17, 57, year: 2026)), isNull, reason: "Jason's photo from three years later");
  });
}
