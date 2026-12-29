import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/place_time.dart';
import '../data/repository.dart';
import '../data/tv_review.dart';
import 'format.dart';
import 'trip_extras.dart';

/// One photo for the review, from the gallery or added by hand.
class Shot {
  Shot(this.key, this.takenMs, this.read, {Future<Uint8List?> Function()? small, this.file}) : _small = small ?? read;

  /// Names the photo in the list of ones left out.
  final String key;
  final int takenMs;
  final Future<Uint8List?> Function() read;
  final Future<Uint8List?> Function() _small;
  final File? file; // added by hand: the app's own copy

  /// Read once, so ticking one photo doesn't reload the others.
  late final Future<Uint8List?> thumb = _small();
}

/// Choosing the photos for the TV review: only the ones from its sessions'
/// dates, with those taken during a session ticked to start with. Jason,
/// 2026-12-29: "let's just filter on the date".
class SessionPhotosScreen extends StatefulWidget {
  const SessionPhotosScreen({
    super.key,
    required this.trips,
    required this.shots,
    required this.used,
    required this.access,
    required this.onToggle,
    required this.onAllow,
    required this.onAdd,
    required this.refresh,
  });

  final List<Trip> trips;
  final List<Shot> Function() shots;
  final bool Function(Shot) used;
  final PhotoAccess Function() access;
  final Future<void> Function(Shot) onToggle;
  final Future<void> Function() onAllow;
  final Future<void> Function() onAdd;

  /// Looks in the gallery again (coming back from the phone's Settings).
  final Future<void> Function() refresh;

  @override
  State<SessionPhotosScreen> createState() => _SessionPhotosScreenState();
}

class _SessionPhotosScreenState extends State<SessionPhotosScreen> {
  late final AppLifecycleListener _life = AppLifecycleListener(onResume: () => unawaited(_do(widget.refresh)));

  @override
  void initState() {
    super.initState();
    _life; // starts listening
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function() f) async {
    await f();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final shots = widget.shots(), access = widget.access();
    final byDay = <int, List<(Shot, Trip)>>{};
    for (final s in shots) {
      final trip = sessionFor(s.takenMs, widget.trips);
      if (trip != null) (byDay[dayOf(trip.stats.start)] ??= []).add((s, trip));
    }
    final days = {for (final t in widget.trips) dayOf(t.stats.start)};
    final when = days.length == 1 ? 'that day' : 'those days';
    const pad = EdgeInsets.symmetric(horizontal: 16);
    return Scaffold(
      appBar: AppBar(title: const Text('Choose photos')),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Text(shots.isEmpty
                  ? 'No photos on this phone are from $when.'
                  : 'Photos from $when. Ticked ones are in the review. Tap to add or leave out.'),
            ),
          ),
          if (access != PhotoAccess.granted)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              sliver: SliverToBoxAdapter(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(access == PhotoAccess.notAsked
                            ? 'Allow all photos, and Catch Log finds the ones from $when for you.'
                            : "Catch Log can't see all your photos. In Settings, tap Permissions, then Photos and videos, "
                                'then Always allow all.'),
                        const SizedBox(height: 12),
                        FilledButton.tonal(
                          onPressed: () => _do(widget.onAllow),
                          child: Text(access == PhotoAccess.notAsked ? 'Allow photo access' : 'Open Settings'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          for (final day in byDay.values)
            ...() {
              final start = day.first.$2.stats.start;
              final times = [
                for (final t in widget.trips)
                  if (dayOf(t.stats.start) == dayOf(start)) '${Fmt.time(t.stats.start)} to ${Fmt.time(t.stats.end)}'
              ];
              return [
                SliverPadding(
                  padding: pad.add(const EdgeInsets.only(top: 12, bottom: 8)),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(Fmt.dayLong(start), style: t.titleMedium),
                        Text('Fishing ${times.join(', ')}', style: t.bodySmall),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: pad,
                  sliver: SliverGrid.builder(
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 140, mainAxisSpacing: 6, crossAxisSpacing: 6),
                    itemCount: day.length,
                    itemBuilder: (_, i) => _Tile(
                      key: ValueKey(day[i].$1.key),
                      shot: day[i].$1,
                      time: Fmt.time(day[i].$2.stats.at(day[i].$1.takenMs)),
                      used: widget.used(day[i].$1),
                      onTap: () => _do(() => widget.onToggle(day[i].$1)),
                    ),
                  ),
                ),
              ];
            }(),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 20, 16, 24 + MediaQuery.paddingOf(context).bottom),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text("Photos that aren't on this phone, such as ones in OneDrive, have to be picked from "
                      'the full list. Any from another date are left out.'),
                  const SizedBox(height: 8),
                  OutlinedButton(onPressed: () => _do(widget.onAdd), child: const Text('Add from OneDrive or files')),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({super.key, required this.shot, required this.time, required this.used, required this.onTap});
  final Shot shot;
  final String time;
  final bool used;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: used,
      label: 'Photo at $time',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: cs.surfaceContainerHighest),
              Opacity(
                opacity: used ? 1 : 0.3,
                child: FutureBuilder<Uint8List?>(
                  future: shot.thumb,
                  builder: (_, snap) => snap.data == null
                      ? const SizedBox.shrink()
                      : Image.memory(snap.data!,
                          fit: BoxFit.cover,
                          cacheWidth: 400,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => const Icon(Icons.broken_image_rounded)),
                ),
              ),
              Positioned(
                right: 4,
                top: 4,
                child: Icon(used ? Icons.check_circle_rounded : Icons.circle_outlined,
                    color: used ? cs.primary : Colors.white, shadows: const [Shadow(blurRadius: 4)]),
              ),
              Positioned(
                left: 6,
                bottom: 4,
                child: Text(time,
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4),
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12, shadows: [Shadow(blurRadius: 4)])),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
