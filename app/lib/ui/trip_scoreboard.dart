import 'package:flutter/material.dart';

import '../core/game.dart';
import '../data/repository.dart';
import '../data/trip_game.dart';
import 'cabin.dart';
import 'format.dart';
import 'theme.dart';

/// The session as a game (docs/game.md), at the top of the trip screen's sheet,
/// laid out like the logger's screen on the lake picture for the part of the day
/// it started (docs/art-direction.md): a column per angler with their name tag,
/// fish and award coins, and who caught the most on a wooden strip.
class TripScoreboard extends StatelessWidget {
  const TripScoreboard({super.key, required this.game, required this.part});
  final TripGame game;
  final DayPart part;

  @override
  Widget build(BuildContext context) {
    final g = game;
    final winner = g.winner;
    final topFish = g.fish.isEmpty ? 0 : g.fish.reduce((a, b) => a > b ? a : b);
    final line = winner != null
        ? '${g.names[winner]} wins the session'
        : topFish > 0
        ? 'A tie at the top'
        : 'No fish this session';
    return LakeBackdrop(
      part: part,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 14, 8, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < g.names.length; i++)
                  Expanded(
                    child: AnglerScore(
                      name: g.names[i],
                      fish: g.fish[i],
                      awards: g.kindsFor(i),
                      digits: g.names.length > 2 ? 40 : 56,
                    ),
                  ),
              ],
            ),
          ),
          WoodStrip(
            height: 28,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (topFish > 0) ...[const Coin(GameKind.sessionWinner, size: 18), const SizedBox(width: 6)],
                Flexible(child: WoodText(line, size: 14)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Every award of the session: its coin, who earned it and when.
class AwardsCard extends StatelessWidget {
  const AwardsCard({super.key, required this.game, required this.catches, required this.at});
  final TripGame game;

  /// The trip's catches, as scored (an award's catch index points into these).
  final List<StoredCatch> catches;

  /// The trip's clock (TripStats.at).
  final DateTime Function(int ms) at;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        child: Column(
          children: [
            for (var k = 0; k < game.awards.length; k++) ...[
              if (k > 0) Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.5)),
              _award(game.awards[k], t, cs),
            ],
          ],
        ),
      ),
    );
  }

  Widget _award(GameAward a, TextTheme t, ColorScheme cs) {
    final time = a.catchIndex == null ? null : catches[a.catchIndex!].time;
    final when = a.catchIndex == null ? 'end of session' : (time == null ? '' : Fmt.time(at(time.millisecondsSinceEpoch)));
    final name = a.angler < game.names.length ? game.names[a.angler] : '?';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Coin(a.kind, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: a.kind.label,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      TextSpan(text: ' · $name'),
                    ],
                  ),
                  style: t.bodyMedium,
                ),
                Text(a.kind.rule, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
          if (when.isNotEmpty) Text(when, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ],
      ),
    );
  }
}

/// The coins a catch earned, with their names, for its card.
class CatchAwards extends StatelessWidget {
  const CatchAwards(this.awards, {super.key});
  final List<GameAward> awards;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final a in awards) Coin(a.kind, size: 18),
        const SizedBox(width: 2),
        Text(
          [for (final a in awards) a.kind.label].join(', '),
          style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// Where a trip happened, for the part of the day it started: its first point, or Sydney.
DayPart tripDayPart(TripData d) {
  final p = d.points.isEmpty ? null : d.points.first;
  return dayPartAt(d.trip.stats.start, p?.lat ?? -33.87, p?.lon ?? 151.21);
}

/// The session's game, from its catches and track, for the anglers on it.
TripGame tripGameOf(TripData d, {required bool fromHome}) =>
    scoreCatches(d.catches, tripAnglers(d.trip.stats.catchesByAngler), track: d.points);
