import 'package:flutter/material.dart';

import '../data/repository.dart';
import '../main.dart';
import '../update/app_update.dart';
import 'anglers_screen.dart';
import 'app_update_screen.dart';
import 'batteries_screen.dart';
import 'dev_screen.dart';
import 'firmware_screen.dart';
import 'format.dart';
import 'home_place_screen.dart';
import 'logger_strip.dart';
import 'old_trips_screen.dart';
import 'samples.dart';
import 'start_fresh.dart';
import 'sync_screen.dart';
import 'trip_screen.dart';

/// Everything that used to be in the ⋮ menu, in three groups: the logger, the
/// data (one Demo switch and Start fresh) and the app.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const SettingsScreen());

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsState {
  const _SettingsState({
    required this.demo,
    required this.demoPending,
    required this.freshPending,
    required this.atHome,
    required this.trips,
    required this.catches,
  });
  final bool demo;
  final bool demoPending;
  final bool freshPending;
  final ({int count, DateTime newest})? atHome;
  final int trips;
  final int catches;
}

class _SettingsScreenState extends State<SettingsScreen> {
  late Repository _repo;
  AppUpdater? _updater;
  Future<_SettingsState>? _state;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final services = AppScope.of(context);
    _repo = services.repo;
    _updater = services.updater;
    if (_state == null) {
      _state = _load();
      _repo.addListener(_reload); // a sync can finish while this is open
    }
  }

  @override
  void dispose() {
    _repo.removeListener(_reload);
    super.dispose();
  }

  Future<_SettingsState> _load() async {
    final trips = await _repo.trips();
    return _SettingsState(
      demo: await _repo.loggerDemo() || await _repo.hasSamples(),
      demoPending: await _repo.loggerDemoPending() != null,
      freshPending: await _repo.freshPending(),
      atHome: await _repo.pointsAtHome(),
      trips: trips.length,
      catches: (await _repo.totals()).catches,
    );
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _state = _load();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: FutureBuilder<_SettingsState>(
        future: _state,
        builder: (context, snap) {
          final s = snap.data;
          if (s == null) return const Center(child: CircularProgressIndicator());
          final updateWaiting = _updater?.update != null;
          return ListView(
            children: [
              const _Group('Logger'),
              ListTile(
                leading: const Icon(Icons.people_alt_rounded),
                title: const Text('Anglers on the buttons'),
                onTap: () => Navigator.of(context).push(AnglersScreen.route()),
              ),
              ListTile(
                leading: const Icon(Icons.home_rounded),
                title: const Text('Home'),
                subtitle: const Text('Where sessions start and end'),
                onTap: () => Navigator.of(context).push(HomePlaceScreen.route()),
              ),
              ListTile(
                leading: const Icon(Icons.battery_5_bar_rounded),
                title: const Text('Batteries'),
                subtitle: const Text('Time and charge on each set'),
                onTap: () => Navigator.of(context).push(BatteriesScreen.route()),
              ),
              ListTile(
                leading: const Icon(Icons.memory_rounded),
                title: const Text('Logger firmware'),
                onTap: () => Navigator.of(context).push(FirmwareScreen.route()),
              ),
              const _Group('Data'),
              SwitchListTile(
                secondary: const Icon(Icons.slideshow_rounded),
                title: const Text('Demo'),
                subtitle: Text(s.demoPending
                    ? 'The Bemm River sample session, here and on the logger (the logger switches at the next sync)'
                    : 'The Bemm River sample session, here and on the logger'),
                value: s.demo,
                onChanged: _busy ? null : (on) => _setDemo(on),
              ),
              ListTile(
                leading: const Icon(Icons.history_rounded),
                title: const Text('Old trips'),
                subtitle: const Text('Bring in trips from GPX files or Google My Maps'),
                onTap: () async {
                  await Navigator.of(context).push(OldTripsScreen.route());
                  _reload();
                },
              ),
              if (s.atHome case final h?)
                ListTile(
                  leading: const Icon(Icons.home_work_rounded),
                  title: const Text('Logged at home'),
                  subtitle: Text('${h.count} GPS ${h.count == 1 ? 'point' : 'points'}, not shown as a trip. '
                      'The newest: ${Fmt.dayShort(h.newest)}, ${Fmt.time(h.newest)}'),
                ),
              ListTile(
                leading: const Icon(Icons.unarchive_outlined),
                title: const Text('Bring back trips'),
                subtitle: const Text('Pick a day that Start fresh put away on the logger'),
                enabled: !_busy && !s.freshPending,
                onTap: _bringBack,
              ),
              ListTile(
                leading: Icon(Icons.restart_alt_rounded, color: Theme.of(context).colorScheme.error),
                title: const Text('Start fresh'),
                subtitle: Text(s.freshPending
                    ? 'This phone is clear. The logger puts its older logs away at a sync after your trip ends.'
                    : 'Clear every trip from this phone and the logger'),
                enabled: !_busy,
                onTap: () => _startFresh(s),
              ),
              const _Group('App'),
              if (_updater != null)
                ListTile(
                  leading: const Icon(Icons.system_update_rounded),
                  title: const Text('App updates'),
                  subtitle: updateWaiting ? const Text('An update is ready') : null,
                  onTap: () => Navigator.of(context).push(AppUpdateScreen.route(_updater!)),
                ),
              ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text('About'),
                onTap: _showAbout,
              ),
              ListTile(
                leading: const Icon(Icons.science_rounded),
                title: const Text('Dev'),
                subtitle: const Text('Logger screen and GPS features to try out'),
                onTap: () => Navigator.of(context).push(DevScreen.route()),
              ),
              const SizedBox(height: 24),
            ],
          );
        },
      ),
    );
  }

  Future<void> _setDemo(bool on) async {
    setState(() => _busy = true);
    try {
      await setDemo(_repo, on);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    _reload();
    if (mounted) await offerSync(context, on ? 'Demo on' : 'Demo off',
        on ? 'The Bemm River sample session is here now. The logger shows it too after the next sync.'
            : 'The sample session is gone from here. The logger goes back to the real one after the next sync.');
  }

  Future<void> _startFresh(_SettingsState s) async {
    if (!await confirmStartFresh(context, trips: s.trips, catches: s.catches)) return;
    if (!mounted) return;
    final pressed = DateTime.now();
    final sync = AppScope.of(context).sync;
    setState(() => _busy = true);
    try {
      await sync.withoutSync(() => _repo.startFresh(now: pressed));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    _reload();
    if (mounted) await offerSync(context, 'This phone is clear',
        'At the next sync the logger moves what it logged before now into an archive folder on its card. '
        'Anything you log from now on still comes to this phone.');
  }

  Future<void> _bringBack() async {
    final id = await Navigator.of(context).push(SyncScreen.route(bringBack: true));
    _reload();
    if (id != null && mounted) await Navigator.of(context).push(TripScreen.route(id));
  }

  void _showAbout() {
    showAboutDialog(
      context: context,
      applicationName: 'The Big League',
      applicationVersion: _updater?.installed?.versionName ?? '0.1.0',
      applicationIcon: const Icon(Icons.phishing_rounded, size: 40),
      children: const [
        Text(
          'A fishing diary for the GPS logger. Everything stays on this phone.\n\n'
          'Maps © OpenFreeMap, © OpenMapTiles, data © OpenStreetMap contributors. '
          'Weather and marine data from Open-Meteo.com (CC BY 4.0).',
        ),
      ],
    );
  }
}

/// Demo on: the sample session in the app and demo mode queued for the logger.
/// Off: both removed. One switch, so the two can't disagree.
Future<void> setDemo(Repository repo, bool on) async {
  if (on) {
    if (!await repo.hasSamples()) await loadSampleTrips(repo);
  } else {
    await repo.removeSamples();
  }
  if (await repo.loggerDemo() != on) await repo.setLoggerDemo(on);
}

/// Says what changed and offers to sync now, for changes the logger gets at the next sync.
/// With a logger in reach the change goes by itself, so there's nothing to ask.
Future<void> offerSync(BuildContext context, String title, String body) async {
  final controller = AppScope.of(context).sync;
  if (controller.link.inReach) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$title. ${whenSent(controller)}')));
    return;
  }
  final sync = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Later')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sync now')),
      ],
    ),
  );
  if (sync == true && context.mounted) await Navigator.of(context).push<int>(SyncScreen.route());
}

class _Group extends StatelessWidget {
  const _Group(this.label);
  final String label;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        label.toUpperCase(),
        style: t.labelLarge?.copyWith(
          letterSpacing: 1.2,
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
