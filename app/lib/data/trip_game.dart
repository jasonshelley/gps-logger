import '../core/game.dart';
import '../core/log_csv.dart';
import 'repository.dart';

/// A session, or the sessions since the trip meter's reset, as the fishing game
/// (docs/game.md): who's playing, every award and each angler's fish. Scored with
/// the same rules as the logger, from the catches that stand and the track.
/// There are no points: anglers rank by fish.
class TripGame {
  TripGame(this.names, this.awards, this.fish);

  /// The anglers, in button order (the logger's), then anyone else on the trip.
  final List<String> names;

  /// Every award, in the order earned (session-end awards last).
  final List<GameAward> awards;
  final List<int> fish;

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

  /// The anglers by fish, then awards.
  List<int> get order => List.generate(names.length, (i) => i)
    ..sort((a, b) => fish[b] != fish[a] ? fish[b] - fish[a] : kindsFor(b).length - kindsFor(a).length);

  /// The angler with the most fish, or null with no fish yet or a tie at the top.
  int? get winner {
    final o = order;
    if (o.isEmpty || fish[o.first] == 0) return null;
    if (o.length > 1 && fish[o[1]] == fish[o.first]) return null;
    return o.first;
  }

  /// This game and [other] together (the trip meter, session by session), by angler name.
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

/// Scores [catches] (one session's, in time order) for [names], placing each on
/// its drift from [track] (the session's track points, in time order).
TripGame scoreCatches(List<StoredCatch> catches, List<String> names, {List<TrackPoint> track = const []}) {
  final all = [
    ...names,
    for (final a in {for (final c in catches) c.angler})
      if (!names.contains(a)) a,
  ];
  int? s(DateTime? t) => t == null ? null : t.millisecondsSinceEpoch ~/ 1000;
  final drifts = assignDrifts([for (final p in track) (s(p.time) ?? 0, p.speedKmh)], [for (final c in catches) s(c.time)]);
  final scored = [
    for (var i = 0; i < catches.length; i++)
      GameCatch(
        angler: all.indexOf(catches[i].angler),
        lat: catches[i].event.lat,
        lon: catches[i].event.lon,
        drift: drifts[i],
      ),
  ];
  final awards = scoreSession(scored, anglers: all.length, over: true);
  final fish = [for (final n in all) catches.where((c) => c.angler == n).length];
  return TripGame(all, awards, fish);
}
