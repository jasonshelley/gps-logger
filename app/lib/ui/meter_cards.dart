import 'package:flutter/material.dart';

import '../core/game.dart';
import '../core/meter.dart';
import '../data/trip_game.dart';
import 'cabin.dart';
import 'format.dart';
import 'theme.dart';

Map<String, int> _withAnglers(Map<String, int> m) => withShownAnglers(m);

/// Like a car's trip meter: catches per angler, distance and time on the water
/// since the last reset, as the home screen's lake banner (docs/art-direction.md):
/// the logger's lake picture for the part of the day, and a column per angler
/// laid out like the logger's screen (name tag, count, points plank and award
/// coins), with the distance and time on a wooden strip along the bottom.
/// [header] (the app bar) sits at the top, over the picture.
class TripMeterCard extends StatelessWidget {
  const TripMeterCard({
    super.key,
    required this.reading,
    required this.since,
    required this.onReset,
    this.game,
    this.part = DayPart.daytime,
    this.header,
  });

  final MeterReading reading;

  /// The last reset, or null if the meter has never been reset.
  final DateTime? since;

  final VoidCallback onReset;

  /// The game over the same span, for each angler's points and coins.
  final TripGame? game;
  final DayPart part;
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final since = this.since;
    final counts = _withAnglers(reading.catchesByAngler);
    final g = game;
    return LakeBackdrop(
      part: part,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?header,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('TRIP METER', style: onLake(fredoka(14, letterSpacing: 1))),
                      Text(
                        since == null ? 'Since the first trip' : 'Since ${Fmt.date(since)}, ${Fmt.time(since)}',
                        style: onLake(t.labelMedium),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: onReset,
                  style: TextButton.styleFrom(foregroundColor: Colors.white, visualDensity: VisualDensity.compact),
                  icon: const Icon(
                    Icons.restart_alt_rounded,
                    size: 18,
                    shadows: [Shadow(color: Colors.black87, blurRadius: 3)],
                  ),
                  label: Text('Reset', style: onLake(t.labelLarge)),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final e in counts.entries)
                  Expanded(
                    child: AnglerScore(
                      name: e.key,
                      fish: e.value,
                      points: g == null || !g.names.contains(e.key) ? 0 : g.points[g.names.indexOf(e.key)],
                      awards: g == null || !g.names.contains(e.key) ? const [] : g.kindsFor(g.names.indexOf(e.key)),
                      digits: counts.length > 2 ? 40 : 56,
                    ),
                  ),
              ],
            ),
          ),
          WoodStrip(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.route_rounded, size: 16, color: kCream),
                const SizedBox(width: 4),
                WoodText(Fmt.distance(reading.distanceM), size: 14),
                const SizedBox(width: 20),
                const Icon(Icons.schedule_rounded, size: 16, color: kCream),
                const SizedBox(width: 4),
                Flexible(child: WoodText('${Fmt.duration(reading.onWater)} on the water', size: 14)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.icon, required this.value, required this.color});
  final IconData icon;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: color.withValues(alpha: 0.8)),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            value,
            style: t.titleMedium?.copyWith(color: color, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }
}

/// Two groups on one line, pushed to the left and right edges; the second
/// wraps below the first when they don't fit side by side.
class _SpreadRow extends StatelessWidget {
  const _SpreadRow({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: 16,
      runSpacing: 12,
      children: children,
    ),
  );
}

/// Everything ever logged: catches per angler, trips, distance and time on
/// the water. A tonal card that pairs with the trip meter above it.
class TotalsCard extends StatelessWidget {
  const TotalsCard({super.key, required this.reading, this.firstTrip});
  final MeterReading reading;
  final DateTime? firstTrip;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    const on = Color(0xFF2B2118);
    final first = firstTrip;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: kCardEdge),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'ALL TIME',
                    style: fredoka(13, color: kWoodDark, letterSpacing: 1),
                  ),
                  if (first != null)
                    TextSpan(
                      text: '  ·  since ${Fmt.date(first)}',
                      style: t.labelMedium?.copyWith(color: on.withValues(alpha: 0.75)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            _SpreadRow(
              children: [
                Wrap(
                  spacing: 22,
                  runSpacing: 8,
                  children: [
                    for (final e in _withAnglers(reading.catchesByAngler).entries)
                      _MiniStat(value: '${e.value}', label: e.key, dot: anglerColor(e.key), color: on),
                    _MiniStat(value: '${reading.trips}', label: reading.trips == 1 ? 'trip' : 'trips', color: on),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _Metric(icon: Icons.route_rounded, value: Fmt.distance(reading.distanceM), color: on),
                    const SizedBox(height: 4),
                    _Metric(icon: Icons.schedule_rounded, value: Fmt.duration(reading.onWater), color: on),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.value, required this.label, required this.color, this.dot});
  final String value;
  final String label;
  final Color color;
  final Color? dot;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: t.titleMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w800,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dot != null) ...[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(label, style: t.labelMedium?.copyWith(color: color.withValues(alpha: 0.75))),
            ),
          ],
        ),
      ],
    );
  }
}
