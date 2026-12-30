import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:catch_log/ble/logger_link.dart';
import 'package:catch_log/ble/protocol.dart';
import 'package:catch_log/data/database.dart';
import 'package:catch_log/data/repository.dart';
import 'package:catch_log/firmware/firmware.dart';
import 'package:catch_log/firmware/firmware_controller.dart';
import 'package:catch_log/sync/logger_session.dart';
import 'package:catch_log/sync/sync_controller.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_logger.dart';

/// Bluetooth with one pretend logger, which advertises while in Transfer mode
/// and not connected, as the real one does.
class FakeRadio implements LoggerRadio {
  FakeRadio({this.make = FakeLogger.new});
  final FakeLogger Function() make;

  bool on = true;
  bool transfer = true;
  int failConnects = 0;
  int connects = 0;
  FakeLogger? up;
  final _changes = StreamController<void>.broadcast();
  StreamController<FoundLogger>? _scan;
  Timer? _beacon;
  bool get scanning => _scan != null;

  void setOn(bool v) {
    on = v;
    _changes.add(null);
  }

  /// The logger goes back to recording.
  void leaveTransfer() {
    transfer = false;
    up?.disconnect();
  }

  @override
  Future<bool> ready() async => on;
  @override
  Stream<void> get changes => _changes.stream;

  @override
  Stream<FoundLogger> adverts() {
    final c = _scan = StreamController<FoundLogger>();
    c.onListen = () => _beacon = Timer.periodic(const Duration(milliseconds: 100), (_) {
          if (transfer && up == null) c.add((id: 'a', name: 'GPS Logger', rssi: -50));
        });
    c.onCancel = () async { // a real future, so fake time can run it
      _beacon?.cancel();
      _scan = null;
    };
    return c.stream;
  }

  @override
  Future<LoggerTransport> connect(String id) async {
    connects++;
    if (failConnects > 0) {
      failConnects--;
      throw StateError('no');
    }
    final l = up = make();
    unawaited(l.disconnected.then((_) => up = up == l ? null : up));
    return l;
  }

  @override
  Future<void> close(LoggerTransport t) async => (t as FakeLogger).disconnect();
}

void main() {
  group('the link', () {
    void run(void Function(FakeAsync a, FakeRadio r, LoggerLink l, List<int> syncs) body) => fakeAsync((a) {
          final r = FakeRadio();
          final l = LoggerLink(r)..now = () => DateTime(2026).add(a.elapsed);
          final syncs = <int>[];
          l.onConnected = () => l.run((_) async {
                syncs.add(a.elapsed.inSeconds);
                l.worked();
              });
          body(a, r, l, syncs);
          l.dispose();
          a.flushMicrotasks();
        });

    test('does nothing until the app is on screen, then connects and syncs by itself', () => run((a, r, l, syncs) {
          a.elapse(const Duration(minutes: 1));
          expect((r.connects, r.scanning), (0, false));
          l.resume();
          a.elapse(const Duration(seconds: 2));
          expect(l.state, LinkState.connected);
          expect(syncs, hasLength(1));
          expect(r.scanning, isFalse, reason: 'no looking while connected');
        }));

    test('finds a logger that is put in Transfer mode later', () => run((a, r, l, syncs) {
          r.transfer = false;
          l.resume();
          a.elapse(const Duration(hours: 1));
          expect((l.state, l.inReach), (LinkState.looking, false));
          r.transfer = true;
          a.elapse(const Duration(seconds: 2));
          expect(syncs, hasLength(1));
        }));

    test('stays connected for the next thing, then lets go once idle', () => run((a, r, l, syncs) {
          l.resume();
          a.elapse(const Duration(seconds: 90));
          var ran = false;
          l.run((_) async => ran = true);
          a.elapse(const Duration(seconds: 1));
          expect((ran, r.connects), (true, 1));
          a.elapse(LoggerLink.idleAfter - const Duration(seconds: 5));
          expect(l.connected, isTrue);
          a.elapse(const Duration(seconds: 10));
          expect((l.connected, l.state), (false, LinkState.resting));
        }));

    test('does not go back to a logger it let go, so the logger can start recording', () => run((a, r, l, syncs) {
          l.resume();
          a.elapse(const Duration(minutes: 3));
          expect(l.state, LinkState.resting);
          a.elapse(const Duration(minutes: 9));
          expect((r.connects, l.inReach), (1, true));
          r.leaveTransfer(); // its 10 minutes are up
          a.elapse(const Duration(minutes: 30));
          expect((r.connects, l.inReach, l.state), (1, false, LinkState.looking));
          r.transfer = true;
          a.elapse(const Duration(seconds: 2));
          expect(syncs, hasLength(2), reason: 'a new visit syncs again');
        }));

    test('leaving the app lets go at once, and coming back does not reconnect', () => run((a, r, l, syncs) {
          l.resume();
          a.elapse(const Duration(seconds: 2));
          l.pause();
          a.elapse(const Duration(seconds: 1));
          expect((l.connected, r.scanning, l.state), (false, false, LinkState.off));
          l.resume();
          a.elapse(const Duration(minutes: 5));
          expect(r.connects, 1);
        }));

    test('leaving the app lets what is under way finish first', () => run((a, r, l, syncs) {
          l.resume();
          a.elapse(const Duration(seconds: 2));
          final op = Completer<void>();
          l.run((_) => op.future);
          l.pause();
          a.elapse(const Duration(minutes: 5));
          expect(l.connected, isTrue);
          op.complete();
          a.elapse(const Duration(seconds: 1));
          expect(l.connected, isFalse);
        }));

    test('something asked for connects while resting', () => run((a, r, l, syncs) {
          l.resume();
          a.elapse(const Duration(minutes: 3));
          expect(l.state, LinkState.resting);
          var ran = false;
          l.run((_) async => ran = true);
          a.elapse(const Duration(seconds: 2));
          expect((ran, r.connects, syncs.length), (true, 2, 1));
        }));

    test('a logger that records all the time: syncs each time the app comes back', () => run((a, r, l, syncs) {
          l.records = true;
          l.resume();
          a.elapse(const Duration(seconds: 2));
          l.pause();
          a.elapse(const Duration(minutes: 1));
          expect((l.connected, r.scanning), (false, false));
          l.resume();
          a.elapse(const Duration(seconds: 2));
          expect(syncs, hasLength(2));
        }));

    test('a logger that records all the time: looks in now and then while the app is open', () => run((a, r, l, syncs) {
          l.records = true;
          l.resume();
          a.elapse(const Duration(minutes: 3));
          expect((l.connected, l.inReach), (false, true), reason: 'it still lets go to save the battery');
          a.elapse(const Duration(hours: 1));
          expect(syncs.length, inInclusiveRange(5, 7));
        }));

    test('a logger that records all the time: walking off and coming back syncs', () => run((a, r, l, syncs) {
          l.records = true;
          l.resume();
          a.elapse(const Duration(seconds: 5));
          r.leaveTransfer(); // out of reach
          a.elapse(const Duration(minutes: 2));
          expect((l.inReach, l.state), (false, LinkState.looking));
          r.transfer = true;
          a.elapse(const Duration(seconds: 2));
          expect(syncs, hasLength(2));
        }));

    test('after a firmware update it leaves the logger alone to test itself, then looks in', () => run((a, r, l, syncs) {
          l.resume();
          a.elapse(const Duration(seconds: 2));
          l.restarting();
          a.elapse(const Duration(seconds: 65));
          expect((l.connected, r.connects), (false, 1));
          a.elapse(const Duration(seconds: 10));
          expect((l.connected, syncs.length), (true, 2));
        }));

    test('one thing at a time', () => run((a, r, l, syncs) {
          l.resume();
          a.elapse(const Duration(seconds: 2));
          final log = <String>[];
          final first = Completer<void>();
          l.run((_) async {
            log.add('a');
            await first.future;
            log.add('a done');
          });
          l.run((_) async => log.add('b'));
          a.elapse(const Duration(seconds: 5));
          expect(log, ['a']);
          first.complete();
          a.elapse(const Duration(seconds: 1));
          expect(log, ['a', 'a done', 'b']);
        }));

    test('no logger: says so, and what waits behind it still runs', () => run((a, r, l, syncs) {
          r.transfer = false;
          l.resume();
          Object? error;
          l.run((_) async {}).then((_) {}, onError: (Object e) {
            error = e;
          });
          a.elapse(const Duration(seconds: 21));
          expect(error, isA<LoggerNotFound>());
          expect((l.state, l.inUse), (LinkState.looking, false));
        }));

    test('tries again a few times when connecting fails, then rests', () => run((a, r, l, syncs) {
          r.failConnects = 99;
          l.resume();
          a.elapse(const Duration(minutes: 5));
          expect((r.connects, l.state), (3, LinkState.resting));
        }));

    test('Bluetooth off, then on', () => run((a, r, l, syncs) {
          r.on = false;
          l.resume();
          a.elapse(const Duration(minutes: 1));
          expect((l.state, r.connects), (LinkState.off, 0));
          r.setOn(true);
          a.elapse(const Duration(seconds: 2));
          expect(syncs, hasLength(1));
        }));
  });

  group('syncing by itself', () {
    late Repository repo;
    late Directory tmp;
    late FakeRadio radio;
    late SyncController sync;
    late FakeLogger card; // what's on the logger's card, whatever the connection
    late List<FakeLogger> visits;

    setUpAll(sqfliteFfiInit);
    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('catchlog');
      repo = Repository(await openAppDatabase(factory: databaseFactoryFfi, path: '${tmp.path}/t.db'),
          logDir: Directory('${tmp.path}/logs'));
      card = FakeLogger();
      card.addRows(LogStream.track, 20261130, [
        for (var i = 0; i < 300; i++)
          '2026-11-30T01:${(i ~/ 60).toString().padLeft(2, '0')}:${(i % 60).toString().padLeft(2, '0')}Z,'
              '${(-37.7 - i * 0.0001).toStringAsFixed(6)},148.900000,3.0,9.0,180.0,1.0,8,10,1,3',
      ]);
      visits = [];
      radio = FakeRadio(make: () {
        final l = FakeLogger()
          ..segments.addAll(card.segments)
          ..acked.addAll(card.acked)
          ..supportsGps = false;
        visits.add(l);
        return l;
      });
      sync = SyncController(repo, link: LoggerLink(radio))..gpsPollEvery = Duration.zero;
    });
    tearDown(() async {
      sync.dispose();
      // Its last look for changes may still be reading, one setting after
      // another. The database serves reads in order, so these come after them.
      for (var i = 0; i < 20; i++) {
        await repo.screenLevelsPending();
      }
      await repo.db.close();
      await tmp.delete(recursive: true);
    });

    Future<void> until(bool Function() ok, String what) async {
      for (var i = 0; i < 500; i++) {
        if (ok()) return;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      fail('never: $what (sync ${sync.phase.name}, ${sync.error}, link ${sync.link.state.name})');
    }

    Future<int> points() async =>
        (await repo.db.rawQuery('SELECT COUNT(*) FROM points')).first.values.first! as int;
    Future<void> settled() async {
      await until(() => sync.phase == SyncPhase.done && !sync.busy, 'synced');
    }

    test('opening the app next to the logger brings the trips over, with nothing pressed', () async {
      sync.link.resume();
      await settled();
      expect(await points(), 300);
      expect(sync.link.connected, isTrue, reason: 'it stays connected');
    });

    test('a change made here goes straight over the open link', () async {
      sync.link.resume();
      await settled();
      await repo.setButtons([const Person(1, 'Jase', 0), const Person(0, 'Sam', 2)]);
      await until(() => visits.single.sent.contains(Cmd.setPerson), 'anglers sent');
      await settled();
      expect(await repo.buttonsPending(), isFalse);
      expect(visits.single.anglers.map((a) => a.$2), ['Jase', 'Sam']);
      expect(radio.connects, 1);
    });

    test('a change the logger refuses is tried once, not over and over', () async {
      sync.link.resume();
      await settled();
      final before = visits.single.sent.where((c) => c == Cmd.hello).length;
      await repo.setGpsFeatures(const GpsFeatures(southPan: true)); // this logger doesn't know it
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await settled();
      expect(await repo.gpsFeaturesPending(), isNotNull);
      expect(visits.single.sent.where((c) => c == Cmd.hello).length, before + 1);
    });

    test('Start fresh during a sync leaves nothing old behind', () async {
      sync.link.resume();
      await until(() => sync.phase == SyncPhase.transferring || sync.phase == SyncPhase.done, 'transferring');
      await sync.withoutSync(() => repo.startFresh());
      await until(() => visits.last.archived != null, 'archived');
      await settled();
      expect(await points(), 0);
      expect(await repo.freshPending(), isFalse);
    });

    test('syncing in the middle of a trip, again and again, gives what one sync gives', () async {
      String row(int i) => '2026-11-30T02:${(i ~/ 60).toString().padLeft(2, '0')}:${(i % 60).toString().padLeft(2, '0')}Z,'
          '${(-37.73 - i * 0.0001).toStringAsFixed(6)},148.900000,3.0,9.0,180.0,1.0,8,10,1,3';
      var logged = 0;
      final r = FakeRadio(make: () {
        final l = FakeLogger(version: 6)
          ..segments.addAll(card.segments)
          ..acked.addAll(card.acked)
          ..supportsGps = false;
        l.recording = (l) {
          if (logged < 900) l.addRows(LogStream.track, 20261130, [row(logged++)]);
        };
        visits.add(l);
        return l;
      });
      sync.dispose();
      sync = SyncController(repo, link: LoggerLink(r))..gpsPollEvery = Duration.zero;
      sync.link.resume();
      await settled();
      expect(sync.link.records, isTrue);
      for (var i = 0; i < 6; i++) {
        await sync.start(auto: true);
      }
      visits.single.recording = null;
      await sync.start(auto: true);
      expect(await points(), 300 + logged);
      final trips = await repo.db.rawQuery('SELECT * FROM trips ORDER BY id');
      await repo.rebuildTrips();
      final whole = await repo.db.rawQuery('SELECT * FROM trips ORDER BY id');
      expect(trips.length, whole.length);
      expect([for (final t in trips) (t['id'], t['end_t'])], [for (final t in whole) (t['id'], t['end_t'])]);
      expect(await repo.loggerRecords(), isTrue, reason: 'remembered for next time');
    });

    test('Start fresh from a logger that never stops recording', () async {
      var n = 0;
      final r = FakeRadio(make: () {
        final l = FakeLogger(version: 6)
          ..segments.addAll(card.segments)
          ..supportsGps = false;
        l.recording = (l) {
          final t = DateTime.now().toUtc().add(const Duration(seconds: 2)).toIso8601String().substring(0, 19);
          l.addRows(LogStream.track, 20261230, ['${t}Z,-37.8,148.9,3.0,9.0,180.0,1.0,8,10,1,3']);
          n++;
        };
        visits.add(l);
        return l;
      });
      await repo.startFresh();
      sync.dispose();
      sync = SyncController(repo, link: LoggerLink(r))..gpsPollEvery = Duration.zero;
      sync.link.resume();
      await settled();
      expect(visits.single.archived, isNotNull);
      expect(await repo.freshPending(), isFalse);
      expect(n, lessThan(40), reason: 'one pass is enough');
      expect(visits.single.segments, isNotEmpty, reason: 'what came after stays');
    });

    test('a link lost part way connects again and finishes', () async {
      var first = true;
      final make = radio.make;
      final r = FakeRadio(make: () {
        final l = make();
        if (first) l.disconnectAfterBytes = 5000;
        first = false;
        return l;
      });
      sync.dispose();
      sync = SyncController(repo, link: LoggerLink(r))..gpsPollEvery = Duration.zero;
      sync.link.resume();
      await until(() => r.connects == 2, 'second try');
      await settled();
      expect(await points(), 300);
    });

    test('a firmware check uses the link the sync left open', () async {
      sync.link.resume();
      await settled();
      final f = FirmwareController(repo, sync.link);
      await sync.link.run((s) => f.runSession(s));
      expect((f.phase, f.logger?.build, radio.connects), (FirmwarePhase.done, 100, 1));
      f.dispose();
    });

    group('a logger update', () {
      final image = FirmwareImage(
          build: 264, version: 'abc1234', bytes: Uint8List.fromList(List.filled(3000, 7)), signature: Uint8List.fromList([0x30, 0x44, 1, 2, 3]));
      late FirmwareController f;
      setUp(() async {
        sync.link.resume();
        await settled();
        f = FirmwareController(repo, sync.link, onRead: sync.firmwareRead);
        sync.onFirmwareRead = f.loggerSaid;
      });
      tearDown(() => f.dispose());
      FwInfoEvent says(int build, UpdateResult r) =>
          FwInfoEvent(build: build, maxSize: 3 << 20, slot: 0, result: r, keyReady: true, version: 'abc1234');

      test('is offered only when the firmware itself is newer, whatever the app\'s version', () {
        sync.bundledBuild = 100;
        expect(sync.loggerFirmware?.build, 100);
        expect(sync.firmwareUpdateAvailable, isFalse);
        sync.bundledBuild = 264;
        expect(sync.firmwareUpdateAvailable, isTrue);
      });

      test('says it worked once the logger has passed its self-test', () async {
        await sync.link.run((s) => f.runSession(s, install: image));
        expect(f.outcome, UpdateOutcome.restarting);
        f.loggerSaid(says(264, UpdateResult.onTrial));
        expect(f.outcome, UpdateOutcome.restarting);
        f.loggerSaid(says(264, UpdateResult.updated));
        expect(f.outcome, UpdateOutcome.updated);
        f.dismiss();
        expect(f.outcome, isNull);
      });

      test('says so when the logger went back', () async {
        await sync.link.run((s) => f.runSession(s, install: image));
        f.loggerSaid(says(100, UpdateResult.rolledBack));
        expect(f.outcome, UpdateOutcome.failed);
        expect(f.problem, contains('went back'));
      });
    });
  });
}
