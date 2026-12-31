import 'dart:io';
import 'dart:typed_data';

import 'package:catch_log/ble/protocol.dart';
import 'package:catch_log/core/catch_events.dart';
import 'package:catch_log/core/streams.dart';
import 'package:catch_log/data/database.dart';
import 'package:catch_log/data/repository.dart';
import 'package:catch_log/sync/logger_session.dart';
import 'package:catch_log/sync/sync_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_logger.dart';

List<String> _lines(String s) => s.split('\n');

String _t(int h, int m, int s) =>
    '2026-11-30T${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}Z';

String _trackRow(int i) => '${_t(1, i ~/ 60, i % 60)},-33.86${i.toString().padLeft(4, '0')},151.209900,12.34,'
    '${i < 5 ? '0.10' : '9.50'},123.45,1.2,9,14,1,A';

void main() {
  sqfliteFfiInit();

  group('check column', () {
    test('CRC-16/CCITT-FALSE check value', () => expect(crc16('123456789'), 0x29B1));
    test('a sealed row verifies; a damaged one, a header or a cut row does not', () {
      final row = sealRow(_trackRow(1)).trim();
      expect(verifiedRow(row), _trackRow(1));
      expect(verifiedRow('$row\r'), _trackRow(1));
      expect(verifiedRow(row.replaceFirst('151.2', '151.3')), isNull);
      expect(verifiedRow(trackHeader.trim()), isNull);
      expect(verifiedRow(row.substring(0, 30)), isNull);
    });
    test('matches a row written by the firmware', () {
      // From the logger's card, 2026-11-30.
      expect(verifiedRow('2026-11-29T23:11:34Z,-33.966104,151.239360,-62.40,3.96,286.63,1.0,2,8,1,A,A218'),
          isNotNull);
      expect(verifiedRow(',1,8274,anglers,,,,,,1:1:Jase:blue|2:2:Matt:orange,2D28'), isNotNull);
    });
    test('a0e22d2\'s short rows (no name field) still read right', () {
      final e = readEventRows([',1,8274,anglers,,,,,,1:1:Jase:blue|2:2:Matt:orange,2D28']).rows.single;
      expect((e.type, e.boot, e.detail), ('anglers', 1, '1:1:Jase:blue|2:2:Matt:orange'));
      final c = readEventRows(['2026-11-29T23:10:54Z,1,13090,clock,,,,,,,F441']).rows.single;
      expect((c.type, c.uptimeMs, c.detail), ('clock', 13090, ''));
    });
  });

  group('rows', () {
    test('track, events and power rows, with or without the header', () {
      final track = readTrackRows(_lines(trackHeader + sealRow(_trackRow(3)) + 'garbage\n'));
      expect(track.rows.single.lat, closeTo(-33.860003, 1e-9));
      expect(track.bad, 1);
      expect(readTrackRows([sealRow(_trackRow(3)).trim()]).rows, hasLength(1));

      final ev = readEventRows([sealRow('${_t(1, 2, 3)},42,1000,catch,1,3,Jase,-33.1,151.2,0,').trim()]).rows.single;
      expect((ev.type, ev.boot, ev.uptimeMs, ev.button, ev.personId, ev.name, ev.fixAgeS),
          ('catch', 42, 1000, 1, 3, 'Jase', 0));
      expect(ev.time, DateTime.utc(2026, 11, 30, 1, 2, 3));

      final pw = readPowerRows([sealRow(',42,758,3962,battery,logging,15').trim()]).rows.single;
      expect((pw.time, pw.boot, pw.millivolts, pw.source, pw.backlightPct), (null, 42, 3962, 'battery', 15));
    });

    test('the anglers detail', () {
      final a = parseAnglersDetail('1:3:Jase:blue|2:7:Matt:orange|bad');
      expect(a.map((e) => (e.button, e.personId, e.name, e.colour)), [(1, 3, 'Jase', 'blue'), (2, 7, 'Matt', 'orange')]);
    });
  });

  group('catches from events', () {
    LogEvent ev(String fields) => readEventRows([sealRow(fields).trim()]).rows.single;

    test('an undated catch is dated from its boot\'s clock event', () {
      final got = deriveCatches([
        ev(',42,5000,catch,1,1,Jase,,,,'),
        ev('${_t(1, 0, 0)},42,65000,clock,,,,,,,'),
      ]);
      expect(got.single.time, DateTime.utc(2026, 11, 30, 0, 59, 0));
      expect(got.single.key, '42:5000');
    });

    test('a boot that never had the time leaves its catch undated', () {
      expect(deriveCatches([ev(',43,5000,catch,1,1,Jase,,,,'), ev('${_t(1, 0, 0)},42,65000,clock,,,,,,,')])
          .single
          .time, isNull);
    });

    test('an undo cancels exactly the catch it names', () {
      final got = deriveCatches([
        ev('${_t(1, 0, 0)},42,1000,catch,1,1,Jase,,,,'),
        ev('${_t(1, 1, 0)},42,61000,catch,1,1,Jase,,,,'),
        ev('${_t(1, 1, 5)},42,66000,undo,1,1,Jase,,,,catch 42:1000'),
      ]);
      expect(got.map((c) => c.key), ['42:61000']);
    });

    test('migrated undos: by time, or the person\'s latest', () {
      final got = deriveCatches([
        ev('${_t(1, 0, 0)},,,catch,1,1,Jase,,,,'),
        ev('${_t(1, 1, 0)},,,catch,2,2,Matt,,,,'),
        ev('${_t(1, 2, 0)},,,catch,1,1,Jase,,,,'),
        ev('${_t(1, 3, 0)},,,undo,1,1,Jase,,,,catch ${_t(1, 0, 0)}'),
        ev(',,,catch,2,2,Matt,,,,'),
        ev(',,,undo,2,2,Matt,,,,'),
      ]);
      expect(got.map((c) => (c.name, c.time)),
          [('Matt', DateTime.utc(2026, 11, 30, 1, 1)), ('Jase', DateTime.utc(2026, 11, 30, 1, 2))]);
    });

    test('the same catch twice (a repeated migration) counts once', () {
      final row = '${_t(1, 0, 0)},,,catch,1,1,Jase,,,,';
      expect(deriveCatches([ev(row), ev(row)]), hasLength(1));
    });
  });

  group('repository and sync', () {
    late Repository repo;
    late Directory tmp;
    final phone = Uint8List.fromList(List.generate(16, (i) => i + 1));

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('catchlog');
      final db = await openAppDatabase(factory: databaseFactoryFfi, path: '${tmp.path}/catch_log.db');
      repo = Repository(db, logDir: Directory('${tmp.path}/logs'));
    });
    tearDown(() async {
      await repo.db.close();
      await tmp.delete(recursive: true);
    });

    FakeLogger aDay({int maxPiece = 64 * 1024}) {
      final l = FakeLogger(maxPiece: maxPiece);
      l.addRows(LogStream.events, 0, [
        ',42,489,boot,,,,,,,fw a0e22d2 reset 1 mode logging',
        ',42,679,anglers,,,,,,,1:1:Jase:blue|2:2:Matt:orange',
        ',42,900,catch,1,1,Jase,,,,', // before the GPS had the time
      ]);
      l.addRows(LogStream.power, 0, [',42,758,4100,battery,logging,90']);
      l.addRows(LogStream.track, 20261130, [for (var i = 0; i < 600; i++) _trackRow(i)]);
      l.addRows(LogStream.events, 20261130, [
        '${_t(1, 0, 0)},42,60900,clock,,,,,,,',
        '${_t(1, 5, 0)},42,360900,catch,2,2,Matt,-33.8601,151.2099,0,',
        '${_t(1, 6, 0)},42,420900,catch,2,2,Matt,-33.8602,151.2099,0,',
        '${_t(1, 6, 10)},42,430900,undo,2,2,Matt,,,,catch 42:420900',
      ]);
      l.addRows(LogStream.power, 20261130, ['${_t(1, 1, 0)},42,120900,4090,battery,logging,15']);
      return l;
    }

    Future<SyncController> sync(FakeLogger logger) async {
      final c = SyncController(repo)..gpsPollEvery = Duration.zero;
      await c.runSession(LoggerSession(logger));
      return c;
    }

    test('days go by the clock where it was logged, not by the UTC file', () async {
      // One file for 27 December UTC: 10 am on the 27th, then 8 am on the 28th in Sydney.
      final l = FakeLogger();
      String row(String t) => '2026-12-${t}Z,-33.86,151.21,5,12.0,90,0.9,8,10,1,3';
      l.addRows(LogStream.track, 20261226, [for (var i = 10; i < 40; i++) row('26T23:$i:00')]);
      l.addRows(LogStream.track, 20261227, [
        for (var i = 10; i < 40; i++) row('27T05:$i:00'),
        for (var i = 10; i < 40; i++) row('27T21:$i:00'),
      ]);
      l.addRows(LogStream.power, 20261227, ['2026-12-27T21:10:00Z,42,758,4100,battery,logging,90']);
      final c = await sync(l);
      expect(c.phase, SyncPhase.done, reason: c.error);
      expect(c.summary.trackDays, {20261227, 20261228});
      expect(c.current, 'Battery · Mon 28 Dec');
      final t = (await repo.trips()).first.stats.start;
      expect((t.day, t.hour, t.minute), (28, 8, 10));
      final set = (await repo.batteries()).single;
      expect((set.last!.day, set.last!.hour), (28, 8));
    });

    test('a whole sync: points, events, power, catches dated and undone, a trip', () async {
      final logger = aDay();
      final c = await sync(logger);
      expect(c.phase, SyncPhase.done, reason: c.error);
      expect(c.summary.newPoints, 600);
      expect(c.summary.newCatches, 2); // Jase (dated by the clock) and Matt's first; Matt's second was undone
      expect(c.summary.tripIds, hasLength(1));
      final catches = await repo.db.query('catches', orderBy: 't');
      expect(catches.map((r) => (r['angler'], r['t'])), [
        ('Jase', DateTime.utc(2026, 11, 30, 0, 59, 0).millisecondsSinceEpoch),
        ('Matt', DateTime.utc(2026, 11, 30, 1, 5).millisecondsSinceEpoch),
      ]);
      expect((await repo.db.rawQuery('SELECT COUNT(*) FROM power')).first.values.first as int?, 2);
      expect((await repo.buttons()).map((p) => (p.id, p.name)), [(1, 'Jase'), (2, 'Matt')]);
      expect(c.anglers, AnglersOutcome.read);

      // Everything is acknowledged: the next sync has nothing to do.
      final again = await sync(logger);
      expect(again.phase, SyncPhase.done);
      expect(again.summary.anythingNew, isFalse);
    });

    test('files the logger couldn\'t read are reported, not called up to date', () async {
      final logger = aDay()..unread = 2;
      final c = await sync(logger);
      expect(c.phase, SyncPhase.done);
      expect(c.summary.unreadFiles, 2);
      expect((await sync(logger..unread = 0)).summary.unreadFiles, 0);
      expect((await sync(logger..unread = null)).summary.unreadFiles, 0); // older firmware
    });

    test('only new rows come next time, and a catch\'s id stays put', () async {
      final logger = aDay();
      await sync(logger);
      final id = (await repo.db.query('catches', where: "angler = 'Matt'")).single['id'];
      logger.addRows(LogStream.track, 20261130, [for (var i = 600; i < 700; i++) _trackRow(i)]);
      final c = await sync(logger);
      expect(c.summary.newPoints, 100);
      expect(c.summary.bytes, lessThan(10000));
      expect((await repo.db.query('catches', where: "angler = 'Matt'")).single['id'], id);
    });

    test('pieces cut mid-row are put back together', () async {
      final logger = aDay(maxPiece: 1000);
      final c = await sync(logger);
      expect(c.phase, SyncPhase.done, reason: c.error);
      expect(c.summary.pieces, greaterThan(40));
      expect(c.summary.newPoints, 600);
      expect(c.summary.badRows, 0);
      // The phone's copy of the day is byte for byte the logger's.
      final copy = File('${tmp.path}/logs/streams/track/20261130.csv').readAsBytesSync();
      expect(copy, logger.segments[(LogStream.track, 20261130)]);
    });

    test('a dropped link keeps what arrived; the next sync carries on', () async {
      final logger = aDay(maxPiece: 4000)..disconnectAfterBytes = 20000;
      final c = await sync(logger);
      expect(c.phase, SyncPhase.failed);
      expect(c.summary.pieces, greaterThan(0));
      final first = (await repo.db.rawQuery('SELECT COUNT(*) FROM points')).first.values.first as int;
      expect(first, inInclusiveRange(1, 599));
      final logger2 = FakeLogger(maxPiece: 4000)
        ..segments.addAll(logger.segments)
        ..acked.addAll(logger.acked);
      final c2 = await sync(logger2);
      expect(c2.phase, SyncPhase.done, reason: c2.error);
      expect((await repo.db.rawQuery('SELECT COUNT(*) FROM points')).first.values.first as int?, 600);
    });

    test('progress climbs once over the whole sync, however many pieces', () async {
      final logger = aDay(maxPiece: 1000);
      final c = SyncController(repo)..gpsPollEvery = Duration.zero;
      final seen = <double>[];
      c.addListener(() {
        if (c.phase == SyncPhase.transferring) seen.add(c.receivedBytes / c.totalBytes);
      });
      await c.runSession(LoggerSession(logger));
      expect(c.summary.pieces, greaterThan(40));
      expect(seen.first, 0);
      expect(seen.last, 1);
      for (var i = 1; i < seen.length; i++) {
        expect(seen[i], greaterThanOrEqualTo(seen[i - 1]));
      }
    });

    test('a piece sent twice counts once in the progress', () async {
      final logger = aDay(maxPiece: 1000)..refuseNextAck = true;
      final all = logger.segments.values.fold(0, (a, s) => a + s.length);
      final c = await sync(logger);
      expect(c.phase, SyncPhase.done, reason: c.error);
      expect(c.totalBytes, all);
      expect(c.receivedBytes, all);
    });

    test('a refused ACK just sends the piece again', () async {
      final logger = aDay()..refuseNextAck = true;
      final c = await sync(logger);
      expect(c.phase, SyncPhase.done, reason: c.error);
      expect(c.summary.newPoints, 600);
    });

    test('anglers set on the phone go to the logger; a rename follows the person', () async {
      final logger = aDay();
      await sync(logger);
      await repo.setButtons(const [Person(2, 'Matthew', 1), Person(0, 'Sam', 2)]);
      expect(await repo.buttonsPending(), isTrue);
      final c = await sync(logger);
      expect(c.anglers, AnglersOutcome.sent);
      expect(await repo.buttonsPending(), isFalse);
      expect(logger.anglers, [(2, 'Matthew', 1), (3, 'Sam', 2)]);
      expect((await repo.buttons()).map((p) => (p.id, p.name)), [(2, 'Matthew'), (3, 'Sam')]);
      // Matt's catch is Matthew's now; Jase's history stays Jase's.
      final names = (await repo.db.query('catches', orderBy: 't')).map((r) => r['angler']).toList();
      expect(names, ['Jase', 'Matthew']);
    });

    test('anglers the logger refuses stay queued, and the sync still runs', () async {
      final logger = aDay();
      await repo.setButtons(const [Person(0, 'Sam', 0), Person(0, 'sam', 1)]);
      final c = await sync(logger);
      expect(c.phase, SyncPhase.done);
      expect(c.anglers, AnglersOutcome.failed);
      expect(await repo.buttonsPending(), isTrue);
      expect(c.summary.newPoints, 600);
    });

    test('erasing the phone gives it a new id, so everything comes again', () async {
      final logger = aDay();
      await sync(logger);
      final id = await repo.phoneId();
      await repo.eraseAll();
      expect(await repo.phoneId(), isNot(id));
      expect(await repo.trips(), isEmpty);
      final c = await sync(logger);
      expect(c.summary.newPoints, 600);
      expect(c.summary.newCatches, 2);
    });

    test('start fresh: the old data goes to the archive, and nothing old comes back', () async {
      final logger = aDay();
      await sync(logger);
      expect(await repo.trips(), isNotEmpty);
      final id = await repo.phoneId();
      await repo.startFresh();
      expect(await repo.trips(), isEmpty);
      expect(await repo.freshPending(), isTrue);
      expect(await repo.phoneId(), id); // so only what this phone hasn't had comes
      final c = await sync(logger);
      expect(c.phase, SyncPhase.done);
      expect((c.summary.newPoints, c.summary.newCatches), (0, 0));
      expect(await repo.trips(), isEmpty);
      expect(await repo.freshPending(), isFalse);
      expect(logger.archives, hasLength(1));
      expect(logger.segments, isEmpty);
      // What's logged from now on syncs as usual.
      logger.addRows(LogStream.track, 20261201, [for (var i = 0; i < 10; i++) _trackRow(i)]);
      expect((await sync(logger)).summary.newPoints, 10);
    });

    // Start fresh pressed part way through the day, at 01:05: the trip after it
    // is the one Jason lost on 2026-12-27.
    for (final newFirmware in [true, false]) {
      test('a trip logged after start fresh reaches the phone (${newFirmware ? 'new' : 'old'} firmware)', () async {
        final logger = aDay(maxPiece: 1000)..freshFrom = newFirmware;
        await repo.startFresh(now: DateTime.utc(2026, 11, 30, 1, 5, 0, 400));
        final c = await sync(logger);
        expect(c.phase, SyncPhase.done, reason: c.error);
        expect(c.summary.newPoints, 300); // 01:05:00 to 01:09:59, none from before
        final trip = (await repo.trips()).single;
        expect(trip.stats.startMs, DateTime.utc(2026, 11, 30, 1, 5).millisecondsSinceEpoch);
        expect(await repo.freshPending(), isFalse);
        expect(logger.sent.indexOf(Cmd.startFresh), greaterThan(logger.sent.lastIndexOf(Cmd.ack)));
        // Old firmware archives it all; the new one keeps the trip.
        expect(logger.segments.containsKey((LogStream.track, 20261130)), newFirmware);
        // More of the same day after that, and nothing twice.
        logger.addRows(LogStream.track, 20261130, [for (var i = 600; i < 620; i++) _trackRow(i)]);
        expect((await sync(logger)).summary.newPoints, 20);
        expect((await repo.trips()).single.stats.pointCount, 320);
      });
    }

    test('start fresh: a dropped link archives nothing, and the next sync carries on', () async {
      final logger = aDay(maxPiece: 1000)..disconnectAfterBytes = 3000;
      await repo.startFresh(now: DateTime.utc(2026, 11, 30, 1, 5));
      expect((await sync(logger)).phase, SyncPhase.failed);
      expect(logger.archives, isEmpty);
      expect(await repo.freshPending(), isTrue);
      final again = aDay(maxPiece: 1000)..acked.addAll(logger.acked);
      expect((await sync(again)).phase, SyncPhase.done);
      expect((await repo.trips()).single.stats.pointCount, 300);
      expect(again.archives, hasLength(1));
    });

    test('start fresh waits while the logger is on a trip or can\'t read a file', () async {
      final logger = aDay()..away = true;
      await repo.startFresh(now: DateTime.utc(2026, 11, 30, 1, 5));
      expect((await sync(logger)).summary.newPoints, 300);
      expect((logger.archives.length, await repo.freshPending()), (0, true));
      logger
        ..away = false
        ..unread = 1;
      await sync(logger);
      expect((logger.archives.length, await repo.freshPending()), (0, true));
      logger.unread = 0;
      await sync(logger);
      expect((logger.archives.length, await repo.freshPending()), (1, false));
    });

    test('bringing back a day from an archive, also one made by old firmware', () async {
      final logger = aDay(maxPiece: 1000);
      // Other days in the archive, and a catch nothing can date.
      logger.addRows(LogStream.track, 20261128, [
        for (var i = 0; i < 50; i++) _trackRow(i).replaceFirst('2026-11-30', '2026-11-28')
      ]);
      logger.addRows(LogStream.events, 0, [',7,1000,catch,1,1,Jase,,,,']);
      logger.archives['20261227-043112'] = Map.of(logger.segments);
      logger.segments.clear();
      // The logger has since logged more, on a day the archive has too.
      logger.addRows(LogStream.track, 20261130, [for (var i = 700; i < 720; i++) _trackRow(i)]);
      await sync(logger);
      expect((await repo.trips()).single.stats.pointCount, 20);

      final before = {for (final e in logger.archives['20261227-043112']!.entries) e.key: List.of(e.value)};
      final c = SyncController(repo);
      c.addListener(() {
        if (c.phase == SyncPhase.choosing) {
          final a = c.archives.single;
          expect((a.firstDay, a.lastDay, a.madeAt), (20261128, 20261130, DateTime.utc(2026, 12, 27, 4, 31, 12)));
          c.choose(a, DateTime.utc(2026, 11, 30, 1).toLocal());
        }
      });
      c.bringBack = true;
      await c.runSession(LoggerSession(logger));
      expect(c.phase, SyncPhase.done, reason: c.error);
      expect((c.summary.newPoints, c.summary.newCatches, c.summary.undatedCatches), (600, 2, 0));
      expect((await repo.trips()).single.stats.pointCount, 620);
      expect(logger.archives['20261227-043112'], before);
      // The next sync goes on where the last one stopped.
      expect((await sync(logger)).summary.newPoints, 0);
      expect((await repo.trips()).single.stats.pointCount, 620);
    });

    test('bringing back needs newer firmware, and Start fresh to be done first', () async {
      final logger = aDay()..freshFrom = false;
      final c = SyncController(repo)..bringBack = true;
      await c.runSession(LoggerSession(logger));
      expect(c.phase, SyncPhase.failed);
      expect(c.error, contains('firmware'));
      await repo.startFresh();
      final d = SyncController(repo)..bringBack = true;
      await d.runSession(LoggerSession(logger));
      expect(d.phase, SyncPhase.failed);
      expect(d.error, contains('Sync first'));
    });

    test('a track already on the phone with no trip_start shows after the app updates', () async {
      final logger = aDay();
      await repo.startFresh();
      await sync(logger);
      // Home, then a drive, as when the trip_start went into the archive.
      logger.addRows(LogStream.events, 20261130, ['${_t(0, 50, 0)},42,99,home,,,,,,,-33.000000 151.000000 100']);
      logger.addRows(LogStream.track, 20261130, [for (var i = 0; i < 600; i++) _trackRow(i)]);
      await sync(logger);
      // As the app before this left it: the points are here, but no trip.
      await repo.db.delete('trips');
      await repo.db.delete('settings', where: "key = 'trip_rules'");
      expect((await repo.pointsAtHome())!.count, 600);
      await repo.upgradeTrips();
      final trip = (await repo.trips()).single;
      expect(trip.stats.pointCount, 600);
      expect(await repo.pointsAtHome(), isNull);
      expect((await repo.db.rawQuery('SELECT COUNT(*) FROM points')).first.values.first, 600);
    });

    test('points logged at home are counted, not shown as a trip', () async {
      final logger = FakeLogger();
      logger.addRows(LogStream.events, 20261130, ['${_t(0, 50, 0)},42,99,home,,,,,,,-33.860000 151.209900 500']);
      logger.addRows(LogStream.track, 20261130, [for (var i = 0; i < 60; i++) _trackRow(i)]);
      final c = await sync(logger);
      expect((c.summary.newPoints, c.summary.tripIds.length), (60, 0));
      expect(await repo.trips(), isEmpty);
      expect((await repo.pointsAtHome())!.count, 60);
    });

    test('GPS features go to the logger, and the chip\'s answer is kept', () async {
      final logger = aDay()..gpsSouthPanState = 3;
      await repo.setGpsFeatures(const GpsFeatures(sea: true, southPan: true));
      final c = await sync(logger);
      expect(c.phase, SyncPhase.done);
      expect(logger.gpsFlags, 3);
      expect(await repo.gpsFeaturesPending(), isNull);
      final (_, r) = (await repo.gpsReport())!;
      expect((r.sea, r.southPan, r.chipName), (GpsSettingState.ok, GpsSettingState.refused, 'u-blox 7'));
      // Another phone changed them: this one follows, and sends nothing.
      logger.gpsFlags = 4;
      logger.sent.clear();
      await sync(logger);
      expect(logger.sent, isNot(contains(Cmd.setGps)));
      expect(await repo.gpsFeatures(), const GpsFeatures(powerSave: true));
    });

    test('screen levels go to the logger, and follow it when another phone changes them', () async {
      final logger = aDay();
      await repo.setScreenLevels(const ScreenLevels(bright: 70, dim: 0));
      await sync(logger);
      expect(logger.screen, [70, 0]);
      expect(await repo.screenLevelsPending(), isNull);
      logger.screen = [100, 12];
      await sync(logger);
      expect(logger.screen, [100, 12]);
      expect(await repo.screenLevels(), const ScreenLevels(bright: 100, dim: 12));
    });

    test('a screen change made while another is on its way stays queued', () async {
      const first = ScreenLevels(dim: 2), second = ScreenLevels(dim: 8);
      await repo.setScreenLevels(second);
      await repo.screenFromLogger(first, delivered: first);
      expect(await repo.screenLevelsPending(), second);
      expect(await repo.screenLevels(), second);
    });

    test('screen levels on firmware from before them stay queued, and the sync still runs', () async {
      final logger = aDay()..supportsScreen = false;
      await repo.setScreenLevels(const ScreenLevels(dim: 0));
      final c = await sync(logger);
      expect(c.phase, SyncPhase.done);
      expect(await repo.screenLevelsPending(), const ScreenLevels(dim: 0));
    });

    test('a GPS change made while another is on its way stays queued', () async {
      const first = GpsFeatures(sea: true);
      await repo.setGpsFeatures(first);
      await repo.setGpsFeatures(const GpsFeatures(southPan: true));
      await repo.gpsFromLogger(
          const GpsEvent(
              features: first,
              sea: GpsSettingState.ok,
              southPan: GpsSettingState.ok,
              powerSave: GpsSettingState.ok,
              quality: 1,
              sats: 8,
              chip: ''),
          delivered: first);
      expect(await repo.gpsFeaturesPending(), const GpsFeatures(southPan: true));
      expect(await repo.gpsFeatures(), const GpsFeatures(southPan: true));
    });

    test('GPS features on firmware from before them stay queued, and the sync still runs', () async {
      final logger = aDay()..supportsGps = false;
      await repo.setGpsFeatures(const GpsFeatures(sea: true));
      final c = await sync(logger);
      expect(c.phase, SyncPhase.done);
      expect(await repo.gpsFeaturesPending(), const GpsFeatures(sea: true));
      expect(await repo.gpsReport(), isNull);
    });

    test('start fresh on firmware from before it: nothing old comes, and it stays queued', () async {
      final logger = aDay()..supportsFresh = false;
      await repo.startFresh();
      final c = await sync(logger);
      expect(c.phase, SyncPhase.done);
      expect(c.summary.freshProblem, contains('firmware'));
      expect(await repo.trips(), isEmpty);
      expect(await repo.freshPending(), isTrue);
    });

    test('the phone id is made once and kept', () async {
      final a = await repo.phoneId();
      expect(a, hasLength(16));
      expect(await repo.phoneId(), a);
      expect(phone, hasLength(16));
    });
  });
}
