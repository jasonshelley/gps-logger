import 'package:flutter/material.dart';

import '../core/game.dart';
import '../core/meter.dart';
import '../data/trip_game.dart';
import 'cabin.dart';
import '../data/repository.dart';
import '../main.dart';
import 'format.dart';
import 'logger_strip.dart';
import 'meter_cards.dart';
import 'route_thumbnail.dart';
import 'settings_screen.dart';
import '../update/app_update.dart';
import 'sync_screen.dart';
import 'theme.dart';
import 'trip_screen.dart';
import 'tv_review_screen.dart';
import 'update_notices.dart';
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

  /// A home is set, so trips start by leaving it.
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
      meterSince: switch (await _repo.meterResetAt()) {
        final t? => await _repo.localTime(t.millisecondsSinceEpoch),
        null => null,
      },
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
  Future<void> _openSync() async {
    final tripId = await Navigator.of(context).push<int>(SyncScreen.route());
    if (tripId != null && mounted) _openTrip(tripId);
  }

  /// The sync under way or just done, without starting another.
  Future<void> _showSync() async {
    final tripId = await Navigator.of(context).push<int>(SyncScreen.route(show: true));
    if (tripId != null && mounted) _openTrip(tripId);
  }

  void _openTrip(int id) => Navigator.of(context).push(TripScreen.route(id));

  Future<void> _tryDemo() async {
    final messenger = ScaffoldMessenger.of(context);
    await setDemo(_repo, true);
    messenger.showSnackBar(const SnackBar(content: Text('Demo on: the Bemm River sample session. Switch it off in Settings.')));
  }

  /// The Settings button, in [colour] over the lake banner.
  Widget _settingsButton({Color? colour}) => IconButton(
        tooltip: 'Settings',
        icon: Badge(isLabelVisible: _updateWaiting, child: Icon(Icons.settings_rounded, color: colour)),
        onPressed: () => Navigator.of(context).push(SettingsScreen.route()),
      );

  /// An update for the app or the logger, each with its one button.
  Widget _notices() {
    final s = AppScope.of(context);
    return SliverToBoxAdapter(
      child: Column(children: [
        if (_updater case final u?) AppUpdateNotice(updater: u),
        LoggerUpdateNotice(firmware: s.firmware, sync: s.sync),
      ]),
    );
  }

  Widget _strip() => SliverToBoxAdapter(
        child: LoggerStrip(sync: AppScope.of(context).sync, onOpen: _showSync, onTrip: _openTrip),
      );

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
              if (data == null || empty) SliverAppBar.large(title: const Text('The Big League'), actions: [_settingsButton()]),
              if (data == null || empty) _notices(),
              if (data == null || empty) _strip(),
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
                          '${AppScope.of(context).sync.link.records == false ? '$findOld ' : 'Switch the logger on and keep the phone near it. '}'
                          'Each trip shows up here, mapped, with every catch.',
                      actions: [
                        FilledButton.icon(
                          onPressed: _openSync,
                          icon: const Icon(Icons.bluetooth_searching_rounded),
                          label: const Text('Sync logger'),
                        ),
                        TextButton(onPressed: _tryDemo, child: const Text('Try it with the demo session')),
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
                              child: Text('The Big League', style: onLake(fredoka(24, color: Colors.white))),
                            ),
                            IconButton(
                              tooltip: 'TV review',
                              icon: const Icon(Icons.tv_rounded, color: Colors.white),
                              onPressed: () => Navigator.of(context).push(TvReviewScreen.route(data.trips.first.id)),
                            ),
                            _settingsButton(colour: Colors.white),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                _notices(),
                _strip(),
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
    final start = s.start;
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
                      Fmt.tripName(start),
                      style: fredoka(17, color: cs.onSurface, weight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${Fmt.time(start)} · ${Fmt.duration(s.duration)} · ${Fmt.distance(s.distanceM)}',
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
