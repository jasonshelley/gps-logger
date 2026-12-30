import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/trips.dart';
import 'package:catch_log/data/repository.dart';
import 'package:catch_log/data/session_photos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  // 3:11 to 5:12 pm on 23 Feb 2023, daylight saving time, at a made-up spot in Victoria.
  final start = DateTime.utc(2023, 2, 23, 4, 11);
  final points = [
    for (var i = 0; i <= 120; i++)
      TrackPoint(time: start.add(Duration(minutes: i)), lat: -37.0 + (i <= 60 ? i : 120 - i) * 2e-4, lon: 145.0, speedKmh: 5, hdop: 1),
  ];
  final stats = computeTripStats(points, const []);
  final trip = Trip(stats.startMs, stats);
  final data = TripData(trip, points, const []);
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

    final found = [
      for (final r in await db.rawQuery('SELECT * FROM files WHERE ${galleryWhere(trip)}'))
        // as photo_manager reads it: the date added when there's no date taken
        if (photoMoment(
                galleryTakenMs(trip, r['_display_name'] as String,
                    (r['datetaken'] ?? (r['date_added']! as int) * 1000) as int),
                data) !=
            null)
          r['_display_name']
    ];
    expect(found, [
      'fish.jpg', 'carried over.jpg', '20230223_162000.jpg', 'PXL_20230223_053000123.jpg', 'sent by a mate.jpg', 'at the ramp.jpg', //
    ]);
    await db.close();
  });

  test('from the same day but another time, a photo needs to be from the track', () {
    int ms(int minute) => stats.startMs + minute * 60000;
    // out and back: at -37 at the start and end, 1.3 km away in the middle
    (double, double) spot(int minute, {double offM = 0}) => (points[minute].lat, 145.0 + offM / 88900);

    expect(photoMoment(ms(10), data, where: (-33, 151)), ms(10), reason: "in the session its place isn't looked at");
    expect(photoMoment(at(9, 0), data), isNull, reason: 'no place');
    expect(photoMoment(at(9, 0), data, where: (0, 0)), isNull);
    expect(photoMoment(at(9, 0), data, where: spot(0, offM: 200)), ms(0), reason: 'at the ramp before going out');
    expect(photoMoment(at(20, 0), data, where: spot(0, offM: 200)), ms(120), reason: 'back at the ramp after');
    expect(photoMoment(at(9, 0), data, where: spot(0, offM: 500)), isNull, reason: 'too far away');
    final mid = photoMoment(at(9, 0), data, where: spot(60))!;
    expect((mid - ms(60)).abs(), lessThan(5 * 60000), reason: 'a clock that was out: when the boat was there');
    expect(photoMoment(at(9, 0, day: 24), data, where: spot(0)), isNull, reason: 'another day');
    expect(photoMoment(at(16, 0, year: 2026), data, where: spot(0)), isNull, reason: 'the same place three years on');
  });

  test('says why there are no photos', () {
    String why(int thatDay, int total, {bool oneDay = true}) =>
        whyNoPhotos(thatDay: thatDay, total: total, oldest: 'March 2025', oneDay: oneDay);
    expect(why(0, 3412), startsWith('None of the 3,412 photos stored on this phone is from that day. The oldest is from March 2025. '));
    expect(why(0, 1), startsWith("The 1 photo stored on this phone isn't from that day."));
    expect(why(0, 0), 'No photos are stored on this phone.');
    expect(why(1, 9), startsWith('1 photo stored on this phone is from that day, but'));
    expect(why(6, 9, oneDay: false), startsWith('6 photos stored on this phone are from those days, but'));
  });
}
