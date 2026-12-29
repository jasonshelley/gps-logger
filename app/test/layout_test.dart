import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show ImageByteFormat;

import 'package:catch_log/ble/ble_link.dart';
import 'package:catch_log/ble/logger_link.dart';
import 'package:catch_log/ble/protocol.dart';
import 'package:catch_log/core/crc32.dart';
import 'package:catch_log/data/database.dart';
import 'package:catch_log/data/repository.dart';
import 'package:catch_log/firmware/firmware_controller.dart';
import 'package:catch_log/main.dart';
import 'package:catch_log/update/app_update.dart';
import 'package:catch_log/sync/sync_controller.dart';
import 'package:catch_log/ui/batteries_screen.dart';
import 'package:catch_log/ui/dev_screen.dart';
import 'package:catch_log/ui/catch_card.dart';
import 'package:catch_log/ui/anglers_screen.dart';
import 'package:catch_log/ui/home_screen.dart';
import 'package:catch_log/ui/meter_cards.dart';
import 'package:catch_log/ui/settings_screen.dart';
import 'package:catch_log/ui/old_trips_screen.dart';
import 'package:catch_log/ui/sync_screen.dart';
import 'package:catch_log/ui/theme.dart';
import 'package:catch_log/ui/trip_screen.dart';
import 'package:catch_log/ui/tv_review_screen.dart';
import 'package:catch_log/ui/widgets.dart';
import 'package:catch_log/core/astro.dart';
import 'package:catch_log/core/meter.dart';
import 'package:catch_log/core/my_maps.dart';
import 'package:catch_log/core/conditions.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/my_map.dart';

/// Renders each screen at the Galaxy S21's size (1080 x 2400 px at 480 dpi,
/// so 360 x 800 dp) with font scales from normal up to the largest Android
/// offers, and fails on any overflow (the yellow-and-black stripes).
///
/// The trip screen itself isn't covered here: its map is a platform view.
/// Its parts (the stats grid and the catch cards) are tested on their own.
const s21 = Size(360, 800);
const fontScales = [1.0, 1.1, 1.3, 1.5, 2.0];

/// A link with a logger next to the phone.
class _NearLink extends LoggerLink {
  _NearLink() : super(const BleRadio());
  @override
  LinkState get state => LinkState.connected;
  @override
  bool get inReach => true;
}

/// With SHOTS set to a folder, saves what's on screen there, to look at.
Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['SHOTS'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    final image = await layer.toImage(Offset.zero & tester.view.physicalSize);
    final png = await image.toByteData(format: ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

class _NoInstaller implements InstallerPlatform {
  @override
  Future<InstalledApp> info() async => const InstalledApp(versionCode: 264, versionName: '0.1.0-b264', canInstall: true);
  @override
  Future<void> install(String apkPath) async {}
  @override
  Future<void> openInstallSettings() async {}
  @override
  Future<void> openUrl(String url) async {}
  @override
  Stream<(String, String?)> get statuses => const Stream.empty();
}

class _FakeUpdater extends AppUpdater {
  _FakeUpdater(Repository repo, http.Client client)
      : super(repo: repo, client: client, platform: _NoInstaller(), downloadDir: Directory.systemTemp);
  @override
  Future<void> checkIfDue() async {}
  void show(UpdatePhase p) {
    phase = p;
    received = 40;
    error = 'Couldn\'t reach GitHub. Check the phone has signal or Wi-Fi.';
    notifyListeners();
  }
}

class _IdleSync extends SyncController {
  _IdleSync(super.repo, {super.link});
  @override
  Future<void> start({bool? bringBack, bool auto = false}) async {}
  bool running = false;
  @override
  bool get busy => running;
  void show(SyncPhase p) {
    phase = p;
    notifyListeners();
  }
}

Future<Repository> _repoWithFixtures(Directory tmp, {bool fixtures = true}) async {
  final db = await openAppDatabase(factory: databaseFactoryFfi, path: '${tmp.path}/catch_log.db');
  final repo = Repository(db, logDir: Directory('${tmp.path}/logs'));
  if (fixtures) {
    for (final f in ['gps20261108.csv', 'gps20261110.csv', 'gpsnodate.csv']) {
      final bytes = File('test/fixtures/$f').readAsBytesSync();
      await repo.importLog(f, bytes, Crc32.of(bytes));
    }
  }
  return repo;
}

Widget _app(AppServices services, Widget home, double scale, {Brightness b = Brightness.light}) => AppScope(
      services: services,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(b),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: home,
      ),
    );

void _useS21(WidgetTester tester) {
  tester.view.physicalSize = s21 * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

final _errors = <String>[];

/// Layout errors since the last call, each with the widget that caused it.
List<String> _overflows(WidgetTester tester) {
  final out = List<String>.of(_errors);
  _errors.clear();
  return out;
}

/// A widget test that records every layout error rather than only the first.
void sweep(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    final old = FlutterError.onError;
    FlutterError.onError = (d) {
      final text = d.toString();
      final where = RegExp(r'lib/ui/[a-z_]+\.dart:\d+:\d+').allMatches(text).map((m) => m[0]).toSet();
      _errors.add('${d.exceptionAsString().split('\n').first} at ${where.join(', ')}');
    };
    try {
      await body(tester);
    } finally {
      FlutterError.onError = old;
      _errors.clear();
    }
  });
}

void _noop() {}

/// The meter cards take their numbers as arguments; they never touch the database.
class _NoDb implements Database {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

void main() {
  sqfliteFfiInit();

  for (final scale in fontScales) {
    sweep('home with trips fits at font ×$scale', (tester) async {
      _useS21(tester);
      final tmp = Directory.systemTemp.createTempSync('catchlog');
      final repo = await tester.runAsync(() => _repoWithFixtures(tmp));
      final services = AppServices(repo: repo!, httpClient: MockClient((_) async => http.Response('', 500)));
      await tester.pumpWidget(_app(services, const HomeScreen(), scale));
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Catch Log'), findsWidgets);
      expect(_overflows(tester), isEmpty);
      // Scroll through the whole list; the trip cards may start off screen.
      var sawTrips = tester.any(find.byType(TripCard));
      for (var i = 0; i < 6; i++) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 300));
        expect(_overflows(tester), isEmpty, reason: 'after scrolling ${i + 1} screens');
        sawTrips |= tester.any(find.byType(TripCard));
      }
      expect(sawTrips, isTrue);
      await tester.runAsync(() => repo.db.close());
    });

    sweep('empty home fits at font ×$scale', (tester) async {
      _useS21(tester);
      final tmp = Directory.systemTemp.createTempSync('catchlog');
      final repo = await tester.runAsync(() => _repoWithFixtures(tmp, fixtures: false));
      final services = AppServices(repo: repo!, httpClient: MockClient((_) async => http.Response('', 500)));
      await tester.pumpWidget(_app(services, const HomeScreen(), scale));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('No trips yet'), findsOneWidget);
      expect(_overflows(tester), isEmpty);
      await tester.runAsync(() => repo.db.close());
    });

    sweep('home says what the logger is doing at font ×$scale', (tester) async {
      _useS21(tester);
      final tmp = Directory.systemTemp.createTempSync('catchlog');
      final repo = await tester.runAsync(() => _repoWithFixtures(tmp));
      final sync = _IdleSync(repo!, link: _NearLink());
      final services = AppServices(repo: repo, httpClient: MockClient((_) async => http.Response('', 500)), sync: sync);
      await tester.pumpWidget(_app(services, const HomeScreen(), scale));
      Future<void> show(SyncPhase p) async {
        sync.show(p);
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await tester.pump(const Duration(milliseconds: 150));
        }
        expect(_overflows(tester), isEmpty, reason: p.name);
      }

      sync
        ..running = true
        ..totalBytes = 400000
        ..receivedBytes = 152000;
      await show(SyncPhase.transferring);
      expect(find.text('Syncing, 38%'), findsOneWidget);
      sync
        ..running = false
        ..summary = (SyncSummary()
          ..pieces = 3
          ..newCatches = 4
          ..tripIds.addAll([1, 2]));
      await show(SyncPhase.done);
      expect(find.text('Synced: 2 trips, 4 new catches'), findsOneWidget);
      // Older firmware: nobody should think it's recording while the phone holds it.
      sync.link.records = false;
      await show(SyncPhase.done);
      expect(find.textContaining('isn\'t recording'), findsOneWidget);
      sync.link.records = true;
      await show(SyncPhase.done);
      expect(find.text('The logger is still recording.'), findsOneWidget);
      expect(find.textContaining('BOOT'), findsNothing);
      await show(SyncPhase.failed);
      expect(find.text('The sync didn\'t finish'), findsOneWidget);
      await tester.runAsync(() => repo.db.close());
    });

    sweep('home offers the app and logger updates at font ×$scale', (tester) async {
      _useS21(tester);
      final tmp = Directory.systemTemp.createTempSync('catchlog');
      final repo = await tester.runAsync(() => _repoWithFixtures(tmp));
      final sync = _IdleSync(repo!, link: _NearLink())
        ..running = false
        ..bundledBuild = 264
        ..loggerFirmware = const FwInfoEvent(
            build: 260, maxSize: 3 << 20, slot: 0, result: UpdateResult.updated, keyReady: true, version: 'abc1234');
      final http.Client client = MockClient((_) async => http.Response('', 500));
      final updater = _FakeUpdater(repo, client)
        ..update = const AppRelease(
            tag: '0.1.0-b270', build: 270, beta: false, notes: '', apkUrl: 'https://x/a.apk', apkSize: 100, sha256: null);
      final services = AppServices(repo: repo, httpClient: client, sync: sync, updater: updater);
      await tester.pumpWidget(_app(services, const HomeScreen(), scale));
      Future<void> settle() async {
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await tester.pump(const Duration(milliseconds: 150));
        }
      }

      final list = find.byType(Scrollable).first;
      Future<void> see(String text) async {
        await tester.scrollUntilVisible(find.text(text), 60, scrollable: list);
        expect(_overflows(tester), isEmpty, reason: text);
      }

      await settle();
      await see('App update available');
      await see('Logger update available');
      await _shot(tester, 'update-notices-$scale');
      expect(find.text('Update now'), findsWidgets);
      for (final (phase, text) in [
        (UpdatePhase.downloading, 'Updating the app, 40%'),
        (UpdatePhase.needsPermission, 'Your phone needs your OK, just once'),
        (UpdatePhase.installing, 'Updating the app'),
        (UpdatePhase.failed, 'The app didn\'t update'),
      ]) {
        await tester.drag(list, const Offset(0, 2000));
        updater.show(phase);
        await tester.pump(const Duration(milliseconds: 200));
        await see(text);
      }
      final f = services.firmware;
      for (final (outcome, text) in [
        (UpdateOutcome.restarting, 'Updating the logger'),
        (UpdateOutcome.updated, 'The logger is up to date'),
        (UpdateOutcome.failed, 'The logger didn\'t update'),
      ]) {
        f.dismiss();
        f
          ..outcome = outcome
          ..problem = 'Couldn\'t find it. Check it\'s switched on and near the phone.';
        sync.show(SyncPhase.idle);
        await tester.pump(const Duration(milliseconds: 200));
        await see(text);
      }
      // Up to date: nothing to say, even with a newer app on the way.
      f.dismiss();
      sync.bundledBuild = 260;
      sync.show(SyncPhase.idle);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Logger update available'), findsNothing);
      await settle(); // the trip cards scrolled past read their routes
      await tester.runAsync(() => repo.db.close());
    });

    sweep('every sync screen state fits at font ×$scale', (tester) async {
      _useS21(tester);
      final tmp = Directory.systemTemp.createTempSync('catchlog');
      final repo = await tester.runAsync(() => _repoWithFixtures(tmp, fixtures: false));
      final sync = _IdleSync(repo!);
      final services = AppServices(repo: repo, httpClient: MockClient((_) async => http.Response('', 500)), sync: sync);
      await tester.pumpWidget(_app(services, const SyncScreen(), scale));
      for (final p in SyncPhase.values) {
        sync.deviceName = 'GPS Logger';
        sync.error = p == SyncPhase.failed
            ? 'The logger disconnected. Everything received so far is saved; the rest comes at the next sync.'
            : null;
        sync.totalBytes = 412000;
        sync.receivedBytes = 160000;
        sync.current = 'Catches and events · before the GPS had the time';
        sync.anglers = p == SyncPhase.done ? AnglersOutcome.failed : AnglersOutcome.sent;
        sync.anglersError = 'The logger refused the anglers (a bad name, or two the same)';
        sync.summary = SyncSummary()
          ..pieces = 9
          ..bytes = 412000
          ..newPoints = 5210
          ..newCatches = 7
          ..undatedCatches = 2
          ..undoneCatches = 1
          ..badRows = 3
          ..unreadFiles = 2
          ..trackDays.addAll([20261108, 20261110])
          ..tripIds.addAll([1, 2]);
        sync.show(p);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 600));
        expect(_overflows(tester), isEmpty, reason: 'phase ${p.name}');
      }
      // Bringing back what Start fresh put away.
      sync.bringBack = true;
      sync.archives = const [
        ArchiveEvent(name: '20261227-043112', firstDay: 20261124, lastDay: 20261227, bytes: 18400000),
        ArchiveEvent(name: 'boot42', firstDay: 20261130, lastDay: 20261130, bytes: 47000),
      ];
      for (final p in [SyncPhase.choosing, SyncPhase.transferring, SyncPhase.done]) {
        sync.summary = SyncSummary()..pieces = 1;
        sync.show(p);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 600));
        expect(_overflows(tester), isEmpty, reason: 'bringing back, ${p.name}');
      }
      expect(find.text('Nothing new from that day'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => repo.db.close());
    });

    sweep('trip meter and totals cards fit at font ×$scale', (tester) async {
      _useS21(tester);
      const big = MeterReading(
        catchesByAngler: {'Jase': 1284, 'Matt': 977},
        distanceM: 12873450,
        onWater: Duration(hours: 1287, minutes: 59),
        trips: 1342,
      );
      for (final b in Brightness.values) {
        await tester.pumpWidget(_app(
          AppServices(
              repo: Repository(_NoDb(), logDir: Directory.systemTemp),
              httpClient: MockClient((_) async => http.Response('', 500))),
          Scaffold(
            body: ListView(children: [
              TripMeterCard(reading: big, since: DateTime.utc(2026, 9, 30, 21, 45), onReset: () {}),
              const TripMeterCard(reading: MeterReading.zero, since: null, onReset: _noop),
              TotalsCard(reading: big, firstTrip: DateTime.utc(2025, 12, 28)),
              const TotalsCard(reading: MeterReading.zero),
            ]),
          ),
          scale,
          b: b,
        ));
        await tester.pump();
        expect(_overflows(tester), isEmpty, reason: b.name);
        for (var i = 0; i < 4; i++) {
          await tester.drag(find.byType(ListView), const Offset(0, -500));
          await tester.pump(const Duration(milliseconds: 300));
          expect(_overflows(tester), isEmpty, reason: '${b.name}, scrolled');
        }
      }
    });

    sweep('resetting from home works and its dialog fits at font ×$scale', (tester) async {
      _useS21(tester);
      final tmp = Directory.systemTemp.createTempSync('catchlog');
      final repo = await tester.runAsync(() => _repoWithFixtures(tmp));
      final services = AppServices(repo: repo!, httpClient: MockClient((_) async => http.Response('', 500)));
      Future<void> settle() async {
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 150));
        }
      }

      await tester.pumpWidget(_app(services, const HomeScreen(), scale));
      await settle();
      expect(find.textContaining('TRIP METER', findRichText: true), findsOneWidget);
      expect(find.text('Since the first trip'), findsOneWidget);
      await tester.tap(find.text('Reset'));
      await settle();
      expect(find.text('Reset the trip meter?'), findsOneWidget);
      expect(_overflows(tester), isEmpty, reason: 'dialog');
      await tester.tap(find.widgetWithText(FilledButton, 'Reset'));
      await settle();
      expect(await tester.runAsync(() => repo.meterResetAt()), isNotNull);
      // The home screen reloads from the database in the background.
      for (var i = 0; i < 40 && tester.any(find.text('Since the first trip')); i++) {
        await settle();
      }
      expect(find.text('Since the first trip'), findsNothing);
      expect(_overflows(tester), isEmpty, reason: 'after the reset');
      await tester.runAsync(() => repo.db.close());
    });

    sweep('trip stats and catch cards fit at font ×$scale', (tester) async {
      _useS21(tester);
      final tmp = Directory.systemTemp.createTempSync('catchlog');
      final repo = await tester.runAsync(() => _repoWithFixtures(tmp));
      final services = AppServices(repo: repo!, httpClient: MockClient((_) async => http.Response('', 500)));
      final trips = await tester.runAsync(() => repo.trips());
      final data = await tester.runAsync(() => repo.tripData(trips!.first.id));
      final catches = data!.catches;
      final at = catches.first.time!;
      final cond = CatchConditions(
        at: at,
        sun: sunTimes(at, -33.86, 151.27),
        sunAltitudeDeg: 30,
        moon: moonIllumination(at),
        windKn: 14.6,
        windDirDeg: 225,
        gustKn: 22.4,
        waveM: 1.42,
        wavePeriodS: 9.8,
        waveDirDeg: 160,
        seaTempC: 19.6,
        pressureHpa: 1013.4,
        pressureTrend: PressureTrend.falling,
        airTempC: 22.3,
      );
      await tester.pumpWidget(_app(
        services,
        Scaffold(
          body: ListView(padding: const EdgeInsets.all(16), children: [
            const StatGrid(children: [
              StatTile(label: 'Duration', value: '4 h 32 m', icon: Icons.schedule_rounded),
              StatTile(label: 'Distance', value: '23.4 km', icon: Icons.route_rounded),
              StatTile(label: 'Moving', value: '2 h 05 m', icon: Icons.directions_boat_rounded),
              StatTile(label: 'Max speed', value: '38.2 km/h', icon: Icons.speed_rounded),
              StatTile(label: 'Sunrise · sunset', value: '5:49a · 7:30p', icon: Icons.wb_twilight_rounded),
              StatTile(label: 'Moon', value: '🌒 12%', icon: Icons.dark_mode_rounded),
            ]),
            for (final c in catches.where((c) => c.time != null)) Center(child: MomentBanner(data: data, c: c)),
            for (final (i, c) in catches.indexed)
              CatchCard(
                catchItem: c,
                number: i + 1,
                tripStartMs: data.trip.stats.startMs,
                at: data.trip.stats.at,
                photos: const [],
                conditions: i.isEven ? cond : null,
                conditionsLoading: false,
                conditionsError: i == 1 ? 'SocketException' : null,
                onRetryConditions: () {},
              ),
          ]),
        ),
        scale,
      ));
      await tester.pump();
      expect(_overflows(tester), isEmpty);
      for (var i = 0; i < 8; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -500));
        await tester.pump(const Duration(milliseconds: 300));
        expect(_overflows(tester), isEmpty);
      }
      await tester.runAsync(() => repo.db.close());
    });

    sweep('the Batteries screen fits, with and without readings, at font ×$scale', (tester) async {
      _useS21(tester);
      final tmp = Directory.systemTemp.createTempSync('catchlog');
      final repo = (await tester.runAsync(() => _repoWithFixtures(tmp, fixtures: false)))!;
      final services = AppServices(repo: repo, httpClient: MockClient((_) async => http.Response('', 500)));
      Future<void> settle() async {
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 150));
        }
      }

      await tester.pumpWidget(_app(services, BatteriesScreen(key: UniqueKey()), scale));
      await settle();
      expect(find.textContaining('No battery readings yet'), findsOneWidget);
      expect(_overflows(tester), isEmpty);

      // An old set run down, then a new one over three days. The first boot's
      // early rows have no time and are dated from its clock event.
      await tester.runAsync(() async {
        final b = repo.db.batch();
        void boot(int n, DateTime at, int minutes, int from, int to) {
          for (var i = 0; i <= minutes; i++) {
            b.insert('power', {
              'boot': n,
              'uptime_ms': i * 60000,
              't': i < 2 ? null : at.add(Duration(minutes: i)).millisecondsSinceEpoch,
              'mv': from + (to - from) * i ~/ minutes,
              'source': 'battery',
              'mode': 'logging',
              'backlight': i % 20 == 0 ? 90 : 15,
            });
          }
          b.insert('events', {
            'key': 'clock $n', 't': at.millisecondsSinceEpoch + 60000, 'boot': n, 'uptime_ms': 60000, //
            'type': 'clock', 'detail': '',
          });
        }

        boot(1, DateTime.utc(2026, 12, 1, 1), 900, 4180, 3500);
        boot(2, DateTime.utc(2026, 12, 11, 11), 300, 4190, 4100);
        boot(3, DateTime.utc(2026, 12, 14, 1), 360, 4110, 4030);
        boot(4, DateTime.utc(2026, 12, 19, 22), 420, 4040, 3960);
        for (final n in [2, 3]) {
          b.insert('events', {'key': 'fw $n', 'boot': n, 'uptime_ms': 300 * 60000, 'type': 'fw_update', 'detail': ''});
        }
        await b.commit(noResult: true);
      });
      final sets = (await tester.runAsync(repo.batteries))!;
      expect(sets, hasLength(2));
      expect(sets.last.first!.millisecondsSinceEpoch, DateTime.utc(2026, 12, 11, 11).millisecondsSinceEpoch);
      expect(sets.last.on, const Duration(hours: 18));

      await tester.pumpWidget(_app(services, BatteriesScreen(key: UniqueKey()), scale));
      await settle();
      expect(find.text('18 h'), findsOneWidget);
      expect(find.textContaining('2 firmware updates, marked'), findsOneWidget);
      expect(_overflows(tester), isEmpty, reason: 'top');
      final chart = find.byType(ChargeChart).first;
      await tester.ensureVisible(chart);
      await tester.pump();
      await tester.tap(chart);
      await tester.pump();
      expect(find.textContaining(' h on: '), findsOneWidget);
      await tester.scrollUntilVisible(find.textContaining('Recharging starts'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(_overflows(tester), isEmpty, reason: 'bottom');
      await tester.runAsync(() => repo.db.close());
    });

    sweep('the Dev screen fits, and its switches queue a change, at font ×$scale', (tester) async {
      _useS21(tester);
      final tmp = Directory.systemTemp.createTempSync('catchlog');
      final repo = await tester.runAsync(() => _repoWithFixtures(tmp, fixtures: false));
      await tester.runAsync(() => repo!.gpsFromLogger(const GpsEvent(
          features: GpsFeatures(sea: true, powerSave: true),
          sea: GpsSettingState.ok,
          southPan: GpsSettingState.ok,
          powerSave: GpsSettingState.refused,
          quality: 1,
          sats: 9,
          chip: '00070000')));
      final services = AppServices(repo: repo!, httpClient: MockClient((_) async => http.Response('', 500)));
      Future<void> settle() async {
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 150));
        }
      }

      Future<void> show(Finder f) => tester.scrollUntilVisible(f, 150, scrollable: find.byType(Scrollable).first);

      await tester.pumpWidget(_app(services, const DevScreen(), scale));
      await settle();
      expect(find.text('Bright: 90%'), findsOneWidget);
      expect(_overflows(tester), isEmpty, reason: 'top');
      await show(find.text('Dim: 10%'));
      await tester.ensureVisible(find.byType(Slider).last);
      await tester.pump();
      await tester.drag(find.byType(Slider).last, const Offset(-400, 0));
      await settle();
      expect(find.text('Dim: Off'), findsOneWidget);
      expect(await tester.runAsync(repo.screenLevelsPending), const ScreenLevels(dim: 0));
      expect(_overflows(tester), isEmpty, reason: 'a level changed');
      await show(find.text('On. The GPS chip confirmed it.'));
      await show(find.text('The GPS chip refused this change.'));
      await show(find.textContaining('u-blox 7'));
      expect(_overflows(tester), isEmpty, reason: 'bottom');
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
      await settle();
      await show(find.text('SouthPAN corrections'));
      await tester.ensureVisible(find.text('SouthPAN corrections'));
      await tester.pump();
      await tester.tap(find.text('SouthPAN corrections'));
      await settle();
      final pending = await tester.runAsync(repo.gpsFeaturesPending);
      expect(pending, const GpsFeatures(sea: true, southPan: true)); // power save went off
      await show(find.text('Sync now'));
      expect(_overflows(tester), isEmpty, reason: 'after a change');
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => repo.db.close());
    });

    sweep('settings and start fresh work from home and the dialogs fit at font ×$scale', (tester) async {
      _useS21(tester);
      final tmp = Directory.systemTemp.createTempSync('catchlog');
      final repo = await tester.runAsync(() => _repoWithFixtures(tmp));
      final services = AppServices(repo: repo!, httpClient: MockClient((_) async => http.Response('', 500)));
      Future<void> settle() async {
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 150));
        }
      }

      await tester.pumpWidget(_app(services, const HomeScreen(), scale));
      await settle();
      await tester.tap(find.byTooltip('Settings'));
      await settle();
      expect(find.text('Anglers on the buttons'), findsOneWidget);
      expect(find.text('Batteries'), findsOneWidget);
      expect(_overflows(tester), isEmpty, reason: 'settings');
      // At large font sizes these are below the fold.
      final list = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(find.text('Demo'), 150, scrollable: list);
      await tester.scrollUntilVisible(find.text('Start fresh'), 150, scrollable: list);
      await tester.pump();
      expect(_overflows(tester), isEmpty, reason: 'settings, scrolled');
      await tester.tap(find.text('Start fresh'));
      await settle();
      expect(find.text('Start fresh?'), findsOneWidget);
      expect(find.textContaining('3 trips'), findsOneWidget);
      expect(_overflows(tester), isEmpty, reason: 'what goes');
      await tester.tap(find.text('Continue'));
      await settle();
      final go = find.widgetWithText(FilledButton, 'Start fresh');
      expect(tester.widget<FilledButton>(go).onPressed, isNull); // not until FRESH is typed
      await tester.enterText(find.byType(TextField), 'fres');
      await tester.pump();
      expect(tester.widget<FilledButton>(go).onPressed, isNull);
      await tester.enterText(find.byType(TextField), 'fresh');
      await tester.pump();
      expect(_overflows(tester), isEmpty, reason: 'type FRESH');
      await tester.tap(go);
      for (var i = 0; i < 40 && !tester.any(find.text('This phone is clear')); i++) {
        await settle();
      }
      expect(find.text('This phone is clear'), findsOneWidget);
      expect(_overflows(tester), isEmpty, reason: 'sync offer');
      await tester.tap(find.text('Later'));
      await settle();
      expect(await tester.runAsync(() => repo.trips()), isEmpty);
      expect(await tester.runAsync(() => repo.freshPending()), isTrue);
      await tester.pageBack();
      for (var i = 0; i < 40 && !tester.any(find.text('Try it with the demo session')); i++) {
        await settle();
      }
      // Back to the first-run empty state.
      expect(find.text('No trips yet'), findsOneWidget);
      expect(find.text('Try it with the demo session'), findsOneWidget);
      expect(_overflows(tester), isEmpty, reason: 'empty home');
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => repo.db.close());
    });

    sweep('the Old trips screen finds a map, adds it and lists it at font ×$scale', (tester) async {
      _useS21(tester);
      final tmp = Directory.systemTemp.createTempSync('catchlog');
      final repo = await tester.runAsync(() => _repoWithFixtures(tmp));
      final services = AppServices(
          repo: repo!, httpClient: MockClient((_) async => http.Response(madeUpMap, 200)));
      Future<void> settle() async {
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 150));
        }
      }

      await tester.pumpWidget(_app(services, OldTripsScreen(pickFiles: () async => [
            XFile.fromData(utf8.encode(madeUpGpx(DateTime.utc(2023, 2, 25, 6, 40), pins: {'Jase': 2})), name: 'day.gpx'),
          ]), scale));
      await settle();
      final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
      await tester.enterText(find.byType(TextField), 'not a link');
      await tester.ensureVisible(find.text('Find trip'));
      await tester.pump();
      await tester.tap(find.text('Find trip'));
      await settle();
      await tester.scrollUntilVisible(find.textContaining("isn't a My Maps link"), 100, scrollable: list);
      expect(_overflows(tester), isEmpty, reason: 'error');

      await tester.scrollUntilVisible(find.byType(TextField), -100, scrollable: list);
      await tester.enterText(find.byType(TextField), 'https://www.google.com/maps/d/edit?mid=abc');
      await tester.ensureVisible(find.text('Find trip'));
      await tester.pump();
      await tester.tap(find.text('Find trip'));
      await settle();
      await tester.scrollUntilVisible(find.text('Add trip'), 100, scrollable: list);
      expect(find.text('Made-up Day'), findsOneWidget);
      expect(find.text('Catches: Jase 2, Matt 1'), findsOneWidget);
      expect(_overflows(tester), isEmpty, reason: 'preview');

      await tester.scrollUntilVisible(find.text('Pick GPX files'), -100, scrollable: list);
      await tester.ensureVisible(find.text('Pick GPX files'));
      await tester.pump();
      await tester.tap(find.text('Pick GPX files'));
      await settle();
      await tester.scrollUntilVisible(find.text('Change start'), 100, scrollable: list);
      expect(find.text('Made-up Day'), findsNothing);
      expect(find.text('Catches: Jase 1'), findsOneWidget);
      expect(_overflows(tester), isEmpty, reason: 'GPX preview');

      // Added straight to the repository: "Add trip" goes on to the trip
      // screen, whose map is a platform view.
      await tester.runAsync(() async => repo.addOldTrip(await fetchMyMap(services.httpClient, 'abc')));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(services, const Scaffold(body: Column(children: [OldTripNote(OldSource.gpx), Expanded(child: OldTripsScreen())])), scale));
      await settle();
      await tester.scrollUntilVisible(find.byTooltip('Remove Made-up Day'), 100,
          scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
      await tester.ensureVisible(find.byTooltip('Remove Made-up Day'));
      await tester.pump();
      expect(_overflows(tester), isEmpty, reason: 'listed');
      await tester.tap(find.byTooltip('Remove Made-up Day'));
      await settle();
      expect(_overflows(tester), isEmpty, reason: 'remove dialog');
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await settle();
      for (var i = 0; i < 20 && tester.any(find.text('On this phone')); i++) {
        await settle();
      }
      expect(find.text('On this phone'), findsNothing);
      await tester.runAsync(() => repo.db.close());
    });

    sweep('the TV review setup fits at font ×$scale, and takes added photos', (tester) async {
      _useS21(tester);
      final tmp = Directory.systemTemp.createTempSync('catchlog');
      final repo = await tester.runAsync(() => _repoWithFixtures(tmp));
      final trip = (await tester.runAsync(() => repo!.trips()))!.firstWhere((t) => t.stats.pointCount > 1);
      final services = AppServices(repo: repo!, httpClient: MockClient((_) async => http.Response('', 500)));
      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
          await tester.pump(const Duration(milliseconds: 150));
        }
      }

      final at = trip.stats.start;
      String two(int n) => n.toString().padLeft(2, '0');
      final name = '${at.year}${two(at.month)}${two(at.day)}_${two(at.hour)}${two(at.minute)}${two(at.second)}.jpg';
      await tester.pumpWidget(_app(
          services,
          TvReviewScreen(tripId: trip.id, findPhotos: false, pickPhotos: () async => [
                XFile.fromData(Uint8List(4), name: name, path: name),
                XFile.fromData(Uint8List(4), name: '20010101_000000.jpg', path: '20010101_000000.jpg'),
              ]),
          scale));
      for (var i = 0; i < 20 && !tester.any(find.text('Start on this phone')); i++) {
        await settle();
      }
      expect(find.text('Start on this phone'), findsOneWidget);
      expect(find.textContaining('no photos'), findsOneWidget);
      expect(_overflows(tester), isEmpty, reason: 'setup');
      final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(find.text('Choose photos'), 100, scrollable: list);
      await tester.ensureVisible(find.text('Choose photos'));
      await tester.pump();
      await tester.tap(find.text('Choose photos'));
      await settle();
      await settle();
      expect(find.textContaining('No photos on this phone'), findsOneWidget);
      await tester.ensureVisible(find.text('Add from OneDrive or files'));
      await tester.pump();
      await tester.tap(find.text('Add from OneDrive or files'));
      for (var i = 0; i < 10 && !tester.any(find.textContaining('Left out')); i++) {
        await settle();
      }
      expect(find.textContaining('1 photo from another date'), findsOneWidget);
      expect(await tester.runAsync(() => repo.reviewPhotoDir.list().length), 1);
      expect(_overflows(tester), isEmpty, reason: 'photo to choose');
      // ticked to start with; a tap leaves it out, and that's kept
      final tick = find.byIcon(Icons.check_circle_rounded);
      expect(tick, findsOneWidget);
      await tester.tap(tick);
      await settle();
      expect(tick, findsNothing);
      expect((await tester.runAsync(repo.photoChoices))!.values, [false]);
      await tester.tap(find.byIcon(Icons.circle_outlined));
      await settle();
      expect((await tester.runAsync(repo.photoChoices))!.values, [true]);
      await tester.pageBack();
      await settle();
      await settle();
      expect(find.textContaining('1 photo'), findsWidgets);
      await tester.scrollUntilVisible(find.text('Remove 1 added'), 50, scrollable: list);
      expect(_overflows(tester), isEmpty, reason: 'photo added');
      await tester.ensureVisible(find.text('Remove 1 added'));
      await tester.pump();
      // the message about the photo left out may still cover the button
      tester.widget<TextButton>(find.widgetWithText(TextButton, 'Remove 1 added')).onPressed!();
      for (var i = 0; i < 10 && tester.any(find.text('Remove 1 added')); i++) {
        await settle();
      }
      expect(await tester.runAsync(() => repo.reviewPhotoDir.list().length), 0);
      await tester.runAsync(() => repo.db.close());
    });

    sweep('the anglers screen fits at font ×$scale', (tester) async {
      _useS21(tester);
      final tmp = Directory.systemTemp.createTempSync('catchlog');
      final repo = await tester.runAsync(() async {
        final r = await _repoWithFixtures(tmp, fixtures: false);
        await r.setButtons(const [Person(1, 'Jase', 0), Person(2, 'Matt', 1), Person(0, 'Bartholomew', 2), Person(9, "O'Brien-Smy", 5)]);
        return r;
      });
      final services = AppServices(repo: repo!, httpClient: MockClient((_) async => http.Response('', 500)));
      await tester.pumpWidget(_app(services, const AnglersScreen(), scale));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(find.text('Anglers'), findsOneWidget);
      expect(_overflows(tester), isEmpty, reason: 'anglers');
      await tester.drag(find.byType(ListView), const Offset(0, -800));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_overflows(tester), isEmpty, reason: 'anglers, scrolled');
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => repo.db.close());
    });
  }

}
