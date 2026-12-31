import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core/place_time.dart';
import 'data/database.dart';
import 'data/repository.dart';
import 'firmware/firmware.dart';
import 'firmware/firmware_controller.dart';
import 'sync/sync_controller.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';
import 'update/app_update.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  loadZoneMap(await rootBundle.load(zoneMapAsset));
  final db = await openAppDatabase();
  final docs = await getApplicationDocumentsDirectory();
  final repo = Repository(db, logDir: Directory(p.join(docs.path, 'logs')));
  await repo.upgradeTrips();
  final client = http.Client();
  final updater = AppUpdater(
    repo: repo,
    client: client,
    platform: ChannelInstaller(),
    downloadDir: Directory(p.join((await getTemporaryDirectory()).path, 'updates')),
  );
  runApp(CatchLogApp(services: AppServices(repo: repo, httpClient: client, updater: updater,
      firmwareStore: FirmwareStore(Directory(p.join(docs.path, 'firmware'))))));
}

/// The app's long-lived objects, reachable from any widget with [AppScope.of].
class AppServices {
  AppServices({required this.repo, required this.httpClient, SyncController? sync, this.updater, FirmwareStore? firmwareStore})
      : sync = sync ?? SyncController(repo) {
    firmware = FirmwareController(repo, this.sync.link, store: firmwareStore, onRead: this.sync.firmwareRead);
    this.sync.onFirmwareRead = firmware.loggerSaid;
  }
  final Repository repo;
  final http.Client httpClient;
  final SyncController sync;

  /// Updates the logger. It carries on when you leave the screen it was started from.
  late final FirmwareController firmware;

  /// App updates from GitHub. Null in tests.
  final AppUpdater? updater;
}

class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.services, required super.child});
  final AppServices services;

  static AppServices of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.services;

  @override
  bool updateShouldNotify(AppScope oldWidget) => services != oldWidget.services;
}

class CatchLogApp extends StatefulWidget {
  const CatchLogApp({super.key, required this.services});
  final AppServices services;

  @override
  State<CatchLogApp> createState() => _CatchLogAppState();
}

/// Looks for the logger while the app is on screen, and only then.
class _CatchLogAppState extends State<CatchLogApp> {
  late final AppLifecycleListener _life;
  SyncController get _sync => widget.services.sync;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(
      onResume: () {
        _sync.link.resume();
        // Back from Android's "Install unknown apps" switch, or from a while away.
        widget.services.updater?.resumed();
      },
      onPause: () {
        // Nobody is there to pick a day, so don't hold the logger for it.
        if (_sync.phase == SyncPhase.choosing) _sync.cancel();
        _sync.link.pause();
      },
    );
    _sync.link.resume();
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      services: widget.services,
      child: MaterialApp(
        title: 'The Big League',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        home: const HomeScreen(),
      ),
    );
  }
}
