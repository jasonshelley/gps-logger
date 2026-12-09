import '../core/game.dart';
import 'repository.dart';

/// A trip, or the trips since the trip meter's reset, as the fishing game
/// (docs/game.md): who's playing, every award, and each angler's points and fish.
/// Scored with the same rules as the logger, from the catches that stand.
class TripGame {
  TripGame(this.names, this.awards, this.fish) : points = gameTotals(awards, names.length);

  /// The anglers, in button order (the logger's), then anyone else on the trip.
  final List<String> names;

  /// Every award, in the order earned (trip-end awards last).
  final List<GameAward> awards;
  final List<int> fish;
  final List<int> points;

  static TripGame empty(List<String> names) => TripGame(names, const [], List.filled(names.length, 0));

  /// The awards one angler earned, oldest first.
  List<GameKind> kindsFor(int angler) => [
    for (final a in awards)
      if (a.angler == angler) a.kind,
  ];

  /// The awards the catch at [index] (in the catches scored) earned.
  List<GameAward> forCatch(int index) => [
    for (final a in awards)
      if (a.catchIndex == index) a,
  ];

  /// The anglers by points, then fish.
  List<int> get order =>
      List.generate(names.length, (i) => i)
        ..sort((a, b) => points[b] != points[a] ? points[b] - points[a] : fish[b] - fish[a]);

  /// The points winner, or null with no points yet.
  int? get winner {
    final o = order;
    return o.isEmpty || points[o.first] == 0 ? null : o.first;
  }

  /// This game and [other] together (the trip meter, trip by trip), by angler name.
  TripGame plus(TripGame other) {
    final names = [
      ...this.names,
      for (final n in other.names)
        if (!this.names.contains(n)) n,
    ];
    int idx(TripGame g, int i) => names.indexOf(g.names[i]);
    final awards = [
      for (final a in this.awards) GameAward(a.kind, idx(this, a.angler), null),
      for (final a in other.awards) GameAward(a.kind, idx(other, a.angler), null),
    ];
    final fish = List.filled(names.length, 0);
    for (var i = 0; i < this.names.length; i++) {
      fish[idx(this, i)] += this.fish[i];
    }
    for (var i = 0; i < other.names.length; i++) {
      fish[idx(other, i)] += other.fish[i];
    }
    return TripGame(names, awards, fish);
  }
}

/// Scores [catches] (one trip's, in time order) for [names]. [start] is when the
/// trip started; [fromHome] whether trips start by leaving home (Early Bird).
TripGame scoreCatches(List<StoredCatch> catches, List<String> names, {DateTime? start, bool fromHome = false}) {
  final all = [
    ...names,
    for (final a in {for (final c in catches) c.angler})
      if (!names.contains(a)) a,
  ];
  final scored = [
    for (final c in catches) GameCatch(time: c.time, angler: all.indexOf(c.angler), lat: c.event.lat, lon: c.event.lon),
  ];
  final awards = scoreTrip(scored, anglers: all.length, start: start, fromHome: fromHome, over: true);
  final fish = [for (final n in all) catches.where((c) => c.angler == n).length];
  return TripGame(all, awards, fish);
}
