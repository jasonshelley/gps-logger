import 'package:flutter/material.dart';

import '../core/game.dart';
import '../data/repository.dart';
import 'format.dart';
import 'theme.dart';

/// The trip as a game (docs/game.md): each angler's points from achievements,
/// ranked, and every award with the catch that earned it. Scored with the same
/// rules as the logger's Leaderboard page, from the catches that stand.
class MatchReport extends StatelessWidget {
  const MatchReport({super.key, required this.data, required this.fromHome});
  final TripData data;

  /// A home is set, so trips start by leaving it (Early Bird counts).
  final bool fromHome;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final s = data.trip.stats;
    // Anglers in button order (the logger's), then anyone else on the trip.
    final names = withShownAnglers(s.catchesByAngler).keys.toList();
    final catches = [
      for (final c in data.catches)
        GameCatch(time: c.time, angler: names.indexOf(c.angler), lat: c.event.lat, lon: c.event.lon),
    ];
    final awards = scoreTrip(catches, anglers: names.length, start: s.start, fromHome: fromHome, over: true);
    final points = gameTotals(awards, names.length);
    final fish = [for (final n in names) s.catchesByAngler[n] ?? 0];
    final order = List.generate(names.length, (i) => i)
      ..sort((a, b) => points[b] != points[a] ? points[b] - points[a] : fish[b] - fish[a]);

    // Who should have won? The points winner beside the most fish, when they differ.
    final topFish = fish.isEmpty ? 0 : fish.reduce((a, b) => a > b ? a : b);
    final fishLeaders = [for (var i = 0; i < names.length; i++) if (fish[i] == topFish && topFish > 0) names[i]];
    final pointsLeader = order.isEmpty || points[order.first] == 0 ? null : names[order.first];
    final split = pointsLeader != null && fishLeaders.isNotEmpty && !fishLeaders.contains(pointsLeader);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.emoji_events_rounded, color: cs.primary),
              const SizedBox(width: 8),
              Text('Match report', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            ]),
            const SizedBox(height: 10),
            for (var r = 0; r < order.length; r++) _standing(context, r, names[order[r]], points[order[r]], fish[order[r]]),
            if (split)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '$pointsLeader won on points, but ${fishLeaders.join(' and ')} caught the most fish.',
                  style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            if (awards.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('No awards this trip.', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              )
            else ...[
              const SizedBox(height: 10),
              const Divider(height: 1),
              const SizedBox(height: 6),
              for (final a in awards) _award(context, a, names),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _standing(BuildContext context, int rank, String name, int points, int fish) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        SizedBox(width: 28, child: Text('${rank + 1}.', style: t.titleSmall?.copyWith(color: cs.onSurfaceVariant))),
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: anglerColor(name), shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(name, style: t.titleSmall)),
        Text('$fish fish', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(width: 16),
        SizedBox(
          width: 64,
          child: Text('$points pts',
              textAlign: TextAlign.right,
              style: t.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()])),
        ),
      ]),
    );
  }

  Widget _award(BuildContext context, GameAward a, List<String> names) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final when = a.catchIndex == null
        ? 'end of trip'
        : (data.catches[a.catchIndex!].time == null ? '' : Fmt.time(data.catches[a.catchIndex!].time!));
    final name = a.angler < names.length ? names[a.angler] : '?';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          margin: const EdgeInsets.only(top: 5),
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: anglerColor(name), shape: BoxShape.circle),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${a.kind.label} · $name', style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
            Text(when.isEmpty ? a.kind.rule : '${a.kind.rule} · $when',
                style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
        Text('+${a.kind.points}', style: t.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w800)),
      ]),
    );
  }
}
