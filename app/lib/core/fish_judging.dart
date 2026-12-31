/// Judging the biggest fish from their photos, at home (docs/app.md, "Judging
/// the biggest fish"), and the trip champion that comes out of it. Pure working
/// out: ui/fish_judging_screen.dart shows it and Repository keeps the answers.
///
/// Nobody measures anything, on the boat or off a photo. For each day the two of
/// them put the big fish in order, biggest first. The biggest of each day then
/// meets the biggest of another, two at a time, until one is left.
library;

/// A fish they called big. [key] names it for good: the catch's time, or when it
/// was added for one with no photo. [who] is who they say caught it, which can
/// differ from the button pressed.
class BigFish {
  const BigFish(this.key, this.who, {this.caughtMs});
  final String key;
  final String who;

  /// When it was caught; null for one added with no photo.
  final int? caughtMs;

  Map<String, Object?> toJson() => {'key': key, 'who': who, if (caughtMs != null) 't': caughtMs};
  static BigFish fromJson(Map<String, Object?> j) => BigFish(j['key']! as String, j['who']! as String, caughtMs: j['t'] as int?);
}

/// One day's judging: its big fish, biggest first. Empty if none was big.
/// [atMs] is a moment in the day's first session, which says what day and trip
/// it belongs to even if the sessions are worked out again.
class JudgedDay {
  const JudgedDay(this.atMs, this.big);
  final int atMs;
  final List<BigFish> big;
}

/// Which of two fish was bigger. [draw] if they couldn't split them, and then
/// the order of the two means nothing.
class Duel {
  const Duel(this.bigger, this.smaller, {this.draw = false});
  final String bigger;
  final String smaller;
  final bool draw;
}

/// Everything judged so far, on every trip.
class Judging {
  const Judging([this.days = const [], this.duels = const []]);
  final List<JudgedDay> days;
  final List<Duel> duels;

  /// The judging of the day with a session from [fromMs] to [toMs], if it's done.
  JudgedDay? dayIn(int fromMs, int toMs) {
    for (final d in days) {
      if (d.atMs >= fromMs && d.atMs <= toMs) return d;
    }
    return null;
  }

  /// With [day] judged, in place of [old] if it was judged before. The old
  /// answers about that day's fish go too: judging again starts it over.
  Judging withDay(JudgedDay day, {JudgedDay? old}) {
    final gone = {for (final f in old?.big ?? const <BigFish>[]) f.key};
    return Judging(
      [for (final d in days) if (!identical(d, old) && d.atMs != old?.atMs) d, day],
      [for (final d in duels) if (!gone.contains(d.bigger) && !gone.contains(d.smaller)) d],
    );
  }

  Judging withDuel(Duel d) => Judging(days, [...duels, d]);

  Map<String, Object?> toJson() => {
    'days': [for (final d in days) {'at': d.atMs, 'big': [for (final f in d.big) f.toJson()]}],
    'duels': [for (final d in duels) [d.bigger, d.smaller, if (d.draw) 1]],
  };

  static Judging fromJson(Map<String, Object?> j) => Judging(
    [
      for (final d in (j['days'] as List? ?? const []).cast<Map<String, Object?>>())
        JudgedDay(d['at']! as int, [for (final f in (d['big']! as List).cast<Map<String, Object?>>()) BigFish.fromJson(f)]),
    ],
    [for (final d in (j['duels'] as List? ?? const []).cast<List<Object?>>()) Duel(d[0]! as String, d[1]! as String, draw: d.length > 2)],
  );
}

/// The biggest fish of [days], as far as the duels say: groups of fish nobody
/// could split. One group is the answer. With more, the first fish of two of
/// them still have to meet.
List<List<BigFish>> biggestOf(List<JudgedDay> days, List<Duel> duels) {
  final tops = [for (final d in days) if (d.big.isNotEmpty) d.big.first];
  final group = {for (final f in tops) f.key: f.key};
  final beaten = <String>{};
  for (final d in duels) {
    final a = group[d.bigger], b = group[d.smaller];
    if (a == null || b == null || !d.draw || a == b) continue;
    group.updateAll((_, g) => g == b ? a : g);
  }
  for (final d in duels) {
    final a = group[d.bigger], b = group[d.smaller];
    if (a != null && b != null && !d.draw && a != b) beaten.add(b);
  }
  final left = <String, List<BigFish>>{};
  for (final f in tops) {
    final g = group[f.key]!;
    if (!beaten.contains(g)) (left[g] ??= []).add(f);
  }
  return [...left.values];
}

/// Who leads the trip: the best of three (Jason, 2026-12-31). Most fish, biggest
/// fish and most big fish count one each, and whoever leads more of them is
/// ahead. A tie in one of them gives it to nobody.
class Standings {
  Standings({required this.names, required this.fish, required this.big, required this.biggest});

  final List<String> names;

  /// Fish caught and big fish, by angler, in the order of [names].
  final List<int> fish;
  final List<int> big;

  /// The biggest fish: more than one if they couldn't split them, empty before
  /// any was judged.
  final List<BigFish> biggest;

  static int? _top(List<int> n) {
    if (n.isEmpty) return null;
    final best = n.reduce((a, b) => a > b ? a : b);
    return best > 0 && n.where((v) => v == best).length == 1 ? n.indexOf(best) : null;
  }

  int? get mostFish => _top(fish);
  int? get mostBig => _top(big);
  int? get biggestFish {
    final who = {for (final f in biggest) f.who};
    final i = who.length == 1 ? names.indexOf(who.single) : -1;
    return i < 0 ? null : i;
  }

  /// How many of the three each angler leads.
  List<int> get won => [
    for (var i = 0; i < names.length; i++) [mostFish, biggestFish, mostBig].where((w) => w == i).length,
  ];

  /// Who's ahead, or null if nobody is.
  int? get leader => _top(won);
}

/// The standings of a trip: [fish] is everyone's count, [days] its judged days.
/// [biggest] is empty while two fish still have to meet.
Standings standings(List<String> names, Map<String, int> fish, List<JudgedDay> days, List<Duel> duels) {
  final all = [...names, for (final d in days) for (final f in d.big) f.who];
  final who = {...all}.toList();
  final left = biggestOf(days, duels);
  return Standings(
    names: who,
    fish: [for (final n in who) fish[n] ?? 0],
    big: [for (final n in who) days.fold(0, (a, d) => a + d.big.where((f) => f.who == n).length)],
    biggest: left.length == 1 ? left.single : const [],
  );
}
