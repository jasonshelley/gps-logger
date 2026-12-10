import 'dart:io';
import 'dart:typed_data';

import 'package:catch_log/ble/protocol.dart';
import 'package:catch_log/core/trips.dart';
import 'package:catch_log/data/database.dart';
import 'package:catch_log/data/repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _min = 60000;

void main() {
  sqfliteFfiInit();

  group('trips with a home', () {
    List<(int, int)> spans(List<TimeWindow> w) => [for (final x in w) (x.startMs ~/ _min, x.endMs ~/ _min)];
    List<int> every(int from, int to, [int step = 1]) => [for (var m = from; m <= to; m += step) m * _min];

    test('no events: split by gaps as before', () {
      final t = [...every(0, 30), ...every(100, 120)];
      expect(spans(splitTripsWithFence(t, [])), [(0, 30), (100, 120)]);
    });

    test('with a home, trips are trip_start to trip_end, and time at home is no trip', () {
      // Logger on at home from 0, leaves at 20, back at 200, sits at home till 300.
      final t = every(0, 300);
      final ev = [
        const FenceEvent(0, FenceKind.homeSet),
        const FenceEvent(20 * _min, FenceKind.tripStart),
        const FenceEvent(200 * _min, FenceKind.tripEnd),
      ];
      expect(spans(splitTripsWithFence(t, ev)), [(20, 200)]);
    });

    test('a long stop out on the water stays one trip', () {
      final t = [...every(20, 60), ...every(180, 200)]; // 2 h with the logger off
      final ev = [
        const FenceEvent(20 * _min, FenceKind.tripStart),
        const FenceEvent(200 * _min, FenceKind.tripEnd),
      ];
      expect(spans(splitTripsWithFence(t, ev)), [(20, 200)]);
    });

    test('a trip still under way runs to the last record', () {
      final t = every(0, 100);
      final ev = [const FenceEvent(0, FenceKind.homeSet), const FenceEvent(50 * _min, FenceKind.tripStart)];
      expect(spans(splitTripsWithFence(t, ev)), [(50, 100)]);
    });

    test('before a home is set, and after it is cleared, trips go by gaps', () {
      final t = [...every(0, 10), ...every(100, 110), ...every(200, 300), ...every(400, 410)];
      final ev = [
        const FenceEvent(150 * _min, FenceKind.homeSet),
        const FenceEvent(220 * _min, FenceKind.tripStart),
        const FenceEvent(250 * _min, FenceKind.tripEnd),
        const FenceEvent(350 * _min, FenceKind.homeCleared),
      ];
      expect(spans(splitTripsWithFence(t, ev)), [(0, 10), (100, 110), (220, 250), (400, 410)]);
    });

    test('reads the event rows', () {
      expect(FenceEvent.kindOf('home', '-33.8 151.2 100'), FenceKind.homeSet);
      expect(FenceEvent.kindOf('home', 'none'), FenceKind.homeCleared);
      expect(FenceEvent.kindOf('trip_start', 'left home'), FenceKind.tripStart);
      expect(FenceEvent.kindOf('catch', ''), isNull);
    });
  });

  group('protocol', () {
    test('SET_HOME and HOME', () {
      final b = encodeSetHome(-33.8523456, 151.2101234, 100);
      expect(b[0], Cmd.setHome);
      final d = ByteData.sublistView(b);
      expect(d.getInt32(1, Endian.little), -338523456);
      expect(d.getInt32(5, Endian.little), 1512101234);
      expect(d.getUint16(9, Endian.little), 100);
      final e = decodeEvent(Uint8List.fromList([Evt.home, 1, ...b.sublist(1, 11), 1])) as HomeEvent;
      expect(e.set, isTrue);
      expect(e.lat, closeTo(-33.8523456, 1e-7));
      expect(e.lon, closeTo(151.2101234, 1e-7));
      expect(e.radiusM, 100);
      expect(e.away, isTrue);
    });
  });

  group('home setting', () {
    late Directory tmp;
    late Repository repo;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('home');
      final db = await openAppDatabase(factory: databaseFactoryFfi, path: '${tmp.path}/catch_log.db');
      repo = Repository(db, logDir: Directory('${tmp.path}/logs'));
    });
    tearDown(() => tmp.delete(recursive: true));

    test('stays pending until the logger takes it', () async {
      expect(await repo.home(), isNull);
      const h = HomeSetting(lat: -33.8, lon: 151.2, radiusM: 200);
      await repo.setHome(h);
      expect((await repo.home())!.radiusM, 200);
      final pending = await repo.homePending();
      expect(pending!.lat, -33.8);
      // Changed again before the sync finished: the newer one stays pending.
      await repo.setHome(const HomeSetting(lat: -33.9, lon: 151.2));
      await repo.homeDelivered(pending);
      expect((await repo.homePending())!.lat, -33.9);
      await repo.homeDelivered((await repo.homePending())!);
      expect(await repo.homePending(), isNull);
      // Clearing it is a change for the logger too.
      await repo.setHome(null);
      expect(await repo.home(), isNull);
      expect((await repo.homePending())!.set, isFalse);
    });
  });

  group('demo mode setting', () {
    late Directory tmp;
    late Repository repo;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('demo');
      final db = await openAppDatabase(factory: databaseFactoryFfi, path: '${tmp.path}/catch_log.db');
      repo = Repository(db, logDir: Directory('${tmp.path}/logs'));
    });
    tearDown(() => tmp.delete(recursive: true));

    test('off and nothing to send at first', () async {
      expect(await repo.loggerDemo(), isFalse);
      expect(await repo.loggerDemoPending(), isNull);
    });

    test('stays pending until the logger takes it', () async {
      await repo.setLoggerDemo(true);
      expect(await repo.loggerDemo(), isTrue);
      expect(await repo.loggerDemoPending(), isTrue);
      // Switched off again before the sync finished: that stays pending.
      await repo.setLoggerDemo(false);
      await repo.loggerDemoDelivered(true);
      expect(await repo.loggerDemoPending(), isFalse);
      await repo.loggerDemoDelivered(false);
      expect(await repo.loggerDemoPending(), isNull);
      expect(await repo.loggerDemo(), isFalse);
    });
  });
}
