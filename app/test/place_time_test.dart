import 'dart:io';
import 'dart:typed_data';

import 'package:catch_log/ble/protocol.dart';
import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/place_time.dart';
import 'package:catch_log/core/replay_link.dart';
import 'package:catch_log/core/trips.dart';
import 'package:catch_log/data/tv_review.dart';
import 'package:catch_log/sync/sync_controller.dart';
import 'package:catch_log/ui/format.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;

const sydney = (-33.87, 151.21), goldCoast = (-28.10, 153.44), bemm = (-37.76, 148.96);

DateTime at((double, double) p, DateTime utc) => placeTime(utc.millisecondsSinceEpoch, p.$1, p.$2);
String show(DateTime t) => '${Fmt.dayShort(t)} ${Fmt.time(t)}';

TripStats tripAt((double, double) p, DateTime utc) => computeTripStats([
      for (var i = 0; i < 60; i++)
        TrackPoint(time: utc.add(Duration(minutes: i)), lat: p.$1 + i * 1e-4, lon: p.$2, speedKmh: 5, hdop: 1),
    ], const []);

void main() {
  final map = ZoneMap(ByteData.sublistView(File(zoneMapAsset).readAsBytesSync()));

  test('the clock database knows every zone on the map', () {
    for (final n in map.names) {
      expect(tz.getLocation(n).name, n);
    }
  });

  test('zones by position, the same as the logger (test/test_tz_map)', () {
    expect(map.nameAt(-33.87, 151.21), 'Australia/Sydney');
    expect(map.nameAt(-37.76, 148.96), 'Australia/Sydney');
    expect(map.nameAt(-28.194, 153.547), 'Australia/Sydney'); // Tweed Heads
    expect(map.nameAt(-28.10, 153.44), 'Australia/Brisbane');
    expect(map.nameAt(-26.5, 154.3), 'Australia/Brisbane'); // out at sea
    expect(map.nameAt(-31.95, 115.86), 'Australia/Perth');
    expect(map.nameAt(-36.85, 174.76), 'Pacific/Auckland');
    for (final lat in [-90.0, 90.0]) {
      for (final lon in [-180.0, 180.0]) {
        expect(map.nameAt(lat, lon), isNotEmpty);
      }
    }
  });

  test('daylight saving starts and ends where it was, on the night', () {
    expect(show(at(sydney, DateTime.utc(2026, 10, 3, 15, 59))), 'Sun 4 Oct 1:59 am');
    expect(show(at(sydney, DateTime.utc(2026, 10, 3, 16))), 'Sun 4 Oct 3:00 am');
    expect(show(at(goldCoast, DateTime.utc(2026, 10, 3, 16))), 'Sun 4 Oct 2:00 am');
    expect(show(at(sydney, DateTime.utc(2027, 4, 3, 15, 59))), 'Sun 4 Apr 2:59 am');
    expect(show(at(sydney, DateTime.utc(2027, 4, 3, 16))), 'Sun 4 Apr 2:00 am');
    // An old winter trip looked at in summer keeps winter time.
    expect(show(at(bemm, DateTime.utc(2023, 6, 30, 21))), 'Sat 1 Jul 7:00 am');
  });

  test('a trip shows the day it was there, and its name fits the time', () {
    // 8 am on the 28th in Sydney is still the 27th in UTC.
    final s = tripAt(sydney, DateTime.utc(2026, 12, 27, 21));
    expect(show(s.start), 'Mon 28 Dec 8:00 am');
    expect(Fmt.time(s.end), '8:59 am');
    expect(Fmt.tripName(s.start), 'Morning trip');
    expect(Fmt.month(tripAt(sydney, DateTime.utc(2026, 11, 30, 20)).start), 'December 2026');
    expect(show(tripAt((-31.95, 115.70), DateTime.utc(2026, 12, 27, 21)).start), 'Mon 28 Dec 5:00 am');
  });

  test('the replay link carries the offset of the place', () {
    Duration offset((double, double) p, DateTime utc) => replaySessionFrom(
        points: [TrackPoint(time: utc, lat: p.$1, lon: p.$2)], catches: const [], anglers: const ['Jase']).utcOffset;
    expect(offset(bemm, DateTime.utc(2026, 12, 27)), const Duration(hours: 11));
    expect(offset(bemm, DateTime.utc(2026, 7, 1)), const Duration(hours: 10));
    expect(offset(goldCoast, DateTime.utc(2026, 12, 27)), const Duration(hours: 10));
    expect(offset((-34.93, 138.60), DateTime.utc(2026, 7, 1)), const Duration(hours: 9, minutes: 30));
  });

  test("a photo's own clock is read as the time where the session was", () {
    expect(photoTaken('20230224_065417.jpg', const [], place: bemm)!.toUtc().millisecondsSinceEpoch,
        DateTime.utc(2023, 2, 23, 19, 54, 17).millisecondsSinceEpoch);
  });

  test('sync names a file by the local days in it', () {
    expect(describePiece(LogStream.track, 20261227, {20261228}), 'Track · Mon 28 Dec');
    expect(describePiece(LogStream.track, 20261227, {20261228, 20261227}), 'Track · Sun 27 Dec to Mon 28 Dec');
    expect(describePiece(LogStream.power, 0, {}), 'Battery · before the GPS had the time');
    expect(describePiece(LogStream.power, 20261227, {}), 'Battery');
  });
}
