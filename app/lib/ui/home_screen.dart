import 'package:flutter/material.dart';

import '../core/game.dart';
import '../core/meter.dart';
import '../data/trip_game.dart';
import 'cabin.dart';
import '../data/repository.dart';
import '../main.dart';
import 'format.dart';
import 'meter_cards.dart';
import 'route_thumbnail.dart';
import '../update/app_update.dart';
import 'anglers_screen.dart';
import 'app_update_screen.dart';
import 'erase.dart';
import 'firmware_screen.dart';
import 'home_place_screen.dart';
import 'samples.dart';
import 'sync_screen.dart';
import 'theme.dart';
import 'trip_screen.dart';
import 'widgets.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeData {
  const _HomeData({
    required this.trips,
    required this.undated,
    required this.lastSync,
    required this.hasSamples,
    required this.meter,
    required this.meterSince,
    required this.totals,
    required this.demo,
    required this.demoPending,
    required this.game,
    required this.part,
  });
  final List<Trip> trips;
  final List<StoredCatch> undated;
  final DateTime? lastSync;
  final bool hasSamples;
  final MeterReading meter;
  final DateTime? meterSince;
  final MeterReading totals;

  /// Demo mode is switched on for the logger, and whether the logger is still to get the change.
  final bool demo;
  final bool demoPending;

  /// The game since the trip meter's reset, and the part of the day now (the banner's picture).
  final TripGame game;
  final DayPart part;
}

class _HomeScreenState extends State<HomeScreen> {
  late Repository _repo;
  Future<_HomeData>? _data;
  AppUpdater? _updater;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _repo = AppScope.of(context).repo;
    _repo.removeListener(_reload);
    _repo.addListener(_reload);
    _data ??= _load();
    final u = AppScope.of(context).updater;
    if (u != null && _updater == null) {
      _updater = u..addListener(_updateChanged);
      u.checkIfDue();
    }
  }

  @override
  void dispose() {
    _repo.removeListener(_reload);
    _updater?.removeListener(_updateChanged);
    super.dispose();
  }

  void _updateChanged() {
    if (mounted) setState(() {});
  }

  bool get _updateWaiting => _updater?.update != null;

  void _reload() {
    // A block body: an arrow would hand setState the Future, which it rejects.
    if (mounted) {
      setState(() {
        _data = _load();
      });
    }
  }

  /// A home is set, so trips start by leaving it (Early Bird counts).
  bool _fromHome = false;

  /// The part of the day now at home, or where the logger last was, or Sydney.
  Future<DayPart> _partNow() async {
    final home = await _repo.home();
    final last = await _repo.lastPosition();
    final (lat, lon) = home != null ? (home.lat, home.lon) : last ?? (-33.87, 151.21);
    return dayPartAt(DateTime.now(), lat, lon);
  }

  Future<_HomeData> _load() async {
    _fromHome = await _repo.home() != null;
    final buttons = await _repo.buttons();
    final people = await _repo.people();
    AnglerStyle.update([for (final p in buttons) (p.name, p.colour)], [for (final p in people) (p.name, p.colour)]);
    return _HomeData(
      trips: await _repo.trips(),
      undated: await _repo.undatedCatches(),
      lastSync: await _repo.lastSync(),
      hasSamples: await _repo.hasSamples(),
      meter: await _repo.meter(),
      meterSince: await _repo.meterResetAt(),
      totals: await _repo.totals(),
      demo: await _repo.loggerDemo(),
      demoPending: await _repo.loggerDemoPending() != null,
      game: await _repo.meterGame(AnglerStyle.shown, fromHome: _fromHome),
      part: await _partNow(),
    );
  }

  Future<void> _resetMeter() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.restart_alt_rounded),
        title: const Text('Reset the trip meter?'),
        content: const Text(
          'Catches, distance and time on the water start again from zero. '
          'Your trips and all-time totals are kept.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Reset')),
        ],
      ),
    );
    if (ok == true) await _repo.resetMeter();
  }

  /// Switches the logger's demo mode, which it takes at the next sync, and offers that sync now.
  Future<void> _toggleDemo(bool on) async {
    await _repo.setLoggerDemo(on);
    if (!mounted) return;
    final sync = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(on ? 'Demo mode on' : 'Demo mode off'),
        content: Text(
          on
              ? 'The logger shows a made-up trip on every page, and catch presses play on it without '
                    'recording anything. It switches over at the next sync.'
              : 'The logger goes back to the real trip at the next sync.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Later')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sync now')),
        ],
      ),
    );
    if (sync == true && mounted) await _openSync();
  }

  Future<void> _openSync() async {
    final tripId = await Navigator.of(context).push<int>(SyncScreen.route());
    if (tripId != null && mounted) _openTrip(tripId);
  }

  void _openTrip(int id) => Navigator.of(context).push(TripScreen.route(id));

  Future<void> _loadSamples() async {
    final messenger = ScaffoldMessenger.of(context);
    final n = await loadSampleTrips(_repo);
    messenger.showSnackBar(SnackBar(content: Text(n > 0 ? 'Added $n sample trips' : 'Sample trips are already here')));
  }

  Future<void> _removeSamples() async {
    await _repo.removeSamples();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sample trips removed')));
    }
  }

  Future<void> _eraseAll(_HomeData data) async {
    final catches = data.totals.catches;
    if (!await confirmEraseAll(context, trips: data.trips.length, catches: catches)) return;
    await _repo.eraseAll();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('This phone is erased. The next sync brings the logger\'s data back.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_HomeData>(
      future: _data,
      builder: (context, snap) {
        final data = snap.data;
        final empty = data != null && data.trips.isEmpty;
        return Scaffold(
          floatingActionButton: data == null || empty
              ? null
              : FloatingActionButton.extended(
                  onPressed: _openSync,
                  icon: const Icon(Icons.bluetooth_searching_rounded),
                  label: const Text('Sync'),
                ),
          body: CustomScrollView(
            slivers: [
              // With trips, the lake banner is the app bar; before that, a plain one.
              if (data == null || empty) SliverAppBar.large(title: const Text('Catch Log'), actions: [_menu(data)]),
              if (_updateWaiting) SliverToBoxAdapter(child: UpdateWaitingCard(updater: _updater!)),
              if (data == null)
                const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
              else if (empty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: MessageView(
                      icon: Icons.phishing_rounded,
                      title: 'No trips yet',
                      body:
                          'Put the logger\'s switch on Transfer, then sync. '
                          'Each trip shows up here, mapped, with every catch.',
                      actions: [
                        FilledButton.icon(
                          onPressed: _openSync,
                          icon: const Icon(Icons.bluetooth_searching_rounded),
                          label: const Text('Sync logger'),
                        ),
                        TextButton(onPressed: _loadSamples, child: const Text('Try it with sample trips')),
                      ],
                    ),
                  ),
                )
              else ...[
                SliverToBoxAdapter(
                  child: TripMeterCard(
                    reading: data.meter,
                    since: data.meterSince,
                    onReset: _resetMeter,
                    game: data.game,
                    part: data.part,
                    header: Padding(
                      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
                      child: SizedBox(
                        height: 56,
                        child: Row(
                          children: [
                            const SizedBox(width: 20),
                            Expanded(
                              child: Text('Catch Log', style: onLake(fredoka(24, color: Colors.white))),
                            ),
                            _menu(data, colour: Colors.white),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: TotalsCard(reading: data.totals, firstTrip: data.trips.lastOrNull?.stats.start),
                ),
                if (data.undated.isNotEmpty) SliverToBoxAdapter(child: _UndatedCard(data.undated)),
                ..._tripSlivers(data.trips),
                const SliverToBoxAdapter(child: SizedBox(height: 96)),
              ],
            ],
          ),
        );
      },
    );
  }

  /// The ⋮ menu, in [colour] over the lake banner.
  Widget _menu(_HomeData? data, {Color? colour}) {
    return PopupMenuButton<String>(
      iconColor: colour,
      onSelected: (v) {
        if (v == 'samples') _loadSamples();
        if (v == 'remove') _removeSamples();
        if (v == 'erase' && data != null) _eraseAll(data);
        if (v == 'anglers') Navigator.of(context).push(AnglersScreen.route());
        if (v == 'firmware') Navigator.of(context).push(FirmwareScreen.route());
        if (v == 'home') Navigator.of(context).push(HomePlaceScreen.route());
        if (v == 'demo' && data != null) _toggleDemo(!data.demo);
        if (v == 'about') _showAbout();
        if (v == 'update' && _updater != null) Navigator.of(context).push(AppUpdateScreen.route(_updater!));
      },
      itemBuilder: (_) => [
        if (data?.hasSamples != true) const PopupMenuItem(value: 'samples', child: Text('Add sample trips')),
        if (data?.hasSamples == true) const PopupMenuItem(value: 'remove', child: Text('Remove sample trips')),
        if (data != null && (data.trips.isNotEmpty || data.undated.isNotEmpty))
          const PopupMenuItem(value: 'erase', child: Text('Erase all data…')),
        const PopupMenuItem(value: 'anglers', child: Text('Anglers on the buttons')),
        const PopupMenuItem(value: 'home', child: Text('Home (where trips start)')),
        const PopupMenuItem(value: 'firmware', child: Text('Logger firmware')),
        CheckedPopupMenuItem(
          value: 'demo',
          checked: data?.demo == true,
          child: Text(data?.demoPending == true ? 'Demo mode on the logger (at next sync)' : 'Demo mode on the logger'),
        ),
        if (_updater != null)
          PopupMenuItem(value: 'update', child: Text(_updateWaiting ? 'App updates (1 ready)' : 'App updates')),
        const PopupMenuItem(value: 'about', child: Text('About')),
      ],
    );
  }

  List<Widget> _tripSlivers(List<Trip> trips) {
    final out = <Widget>[];
    String? month;
    final group = <Trip>[];
    void flush() {
      if (group.isEmpty) return;
      final items = List.of(group);
      out.add(SliverToBoxAdapter(child: _MonthHeader(month!)));
      out.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.separated(
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (_, i) => TripCard(
              trip: items[i],
              game: _repo.tripGame(items[i], tripAnglers(items[i].stats.catchesByAngler), fromHome: _fromHome),
              onTap: () => _openTrip(items[i].id),
            ),
          ),
        ),
      );
      group.clear();
    }

    for (final t in trips) {
      final m = Fmt.month(t.stats.start);
      if (m != month) {
        flush();
        month = m;
      }
      group.add(t);
    }
    flush();
    return out;
  }

  void _showAbout() {
    showAboutDialog(
      context: context,
      applicationName: 'Catch Log',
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

class _MonthHeader extends StatelessWidget {
  const _MonthHeader(this.label);
  final String label;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 10),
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

class _UndatedCard extends StatelessWidget {
  const _UndatedCard(this.catches);
  final List<StoredCatch> catches;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final names = <String, int>{};
    for (final c in catches) {
      names[c.angler] = (names[c.angler] ?? 0) + 1;
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Card(
        color: cs.secondaryContainer.withValues(alpha: 0.5),
        child: ListTile(
          leading: const Icon(Icons.event_busy_rounded),
          title: Text('${catches.length} ${catches.length == 1 ? 'catch' : 'catches'} without a date'),
          subtitle: Text(
            '${names.entries.map((e) => '${e.key} ${e.value}').join(', ')} · '
            'pressed before the GPS had ever had a fix, so they can\'t go in a trip',
          ),
        ),
      ),
    );
  }
}

class TripCard extends StatelessWidget {
  const TripCard({super.key, required this.trip, required this.onTap, this.game});
  final Trip trip;
  final VoidCallback onTap;

  /// The trip as the game: each angler's points and coins show beside their catches.
  final Future<TripGame>? game;

  @override
  Widget build(BuildContext context) {
    final s = trip.stats;
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final start = Fmt.local(s.startMs);
    final anglers = withShownAnglers(s.catchesByAngler);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              RouteThumbnail(trip: trip, size: 84),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      Fmt.dayShort(start).toUpperCase(),
                      style: t.labelMedium?.copyWith(color: kDayLabel, letterSpacing: 0.8, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      Fmt.tripName(s.startMs),
                      style: fredoka(17, color: cs.onSurface, weight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${Fmt.timeMs(s.startMs)} · ${Fmt.duration(s.duration)} · ${Fmt.distance(s.distanceM)}',
                      style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 8),
                    FutureBuilder<TripGame>(
                      future: game,
                      builder: (context, snap) {
                        final g = snap.data;
                        if (g == null) {
                          return Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [for (final e in anglers.entries) AnglerCount(e.key, e.value, dense: true)],
                          );
                        }
                        // A line per angler: their catches, points and coins.
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final e in anglers.entries)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    AnglerCount(e.key, e.value, dense: true),
                                    if (g.names.contains(e.key)) ...[
                                      Text(
                                        '${g.points[g.names.indexOf(e.key)]} pts',
                                        style: fredoka(12, color: kWoodDark),
                                      ),
                                      CoinRow(
                                        g.kindsFor(g.names.indexOf(e.key)),
                                        max: 8,
                                        alignment: WrapAlignment.start,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
