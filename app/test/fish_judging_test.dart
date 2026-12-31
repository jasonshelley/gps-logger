import 'dart:convert';

import 'package:catch_log/core/fish_judging.dart';
import 'package:flutter_test/flutter_test.dart';

BigFish f(String key, String who) => BigFish(key, who, caughtMs: 1);
List<String> keys(List<List<BigFish>> g) => [for (final l in g) [for (final x in l) x.key].join('=')];

void main() {
  final tue = JudgedDay(100, [f('a', 'Jase'), f('b', 'Matt')]);
  final wed = JudgedDay(200, [f('c', 'Matt')]);
  final thu = JudgedDay(300, [f('d', 'Matt'), f('e', 'Matt')]);
  const none = JudgedDay(400, []);

  test('the biggest of each day meet until one is left', () {
    expect(biggestOf([], []), isEmpty);
    expect(biggestOf([none], []), isEmpty);
    expect(keys(biggestOf([tue, none], [])), ['a']);
    expect(keys(biggestOf([tue, wed, thu], [])), ['a', 'c', 'd']);
    expect(keys(biggestOf([tue, wed, thu], const [Duel('a', 'c')])), ['a', 'd']);
    expect(keys(biggestOf([tue, wed, thu], const [Duel('a', 'c'), Duel('d', 'a')])), ['d']);
  });

  test("two they can't split share it, and lose it together", () {
    const draw = Duel('a', 'c', draw: true);
    expect(keys(biggestOf([tue, wed], const [draw])), ['a=c']);
    expect(keys(biggestOf([tue, wed, thu], const [draw, Duel('d', 'a')])), ['d']);
    expect(keys(biggestOf([tue, wed, thu], const [draw, Duel('c', 'd')])), ['a=c']);
  });

  test('judging a day again starts it over and keeps the rest', () {
    var j = const Judging().withDay(tue).withDay(wed).withDay(thu);
    j = j.withDuel(const Duel('a', 'c')).withDuel(const Duel('a', 'd'));
    final again = j.withDay(JudgedDay(300, [f('e', 'Matt')]), old: thu);
    expect(again.days.length, 3);
    expect(again.dayIn(250, 350)!.big.single.key, 'e');
    expect(again.duels.length, 1);
    expect(keys(biggestOf(again.days, again.duels)), ['a', 'e']);
    // the winner's day judged again: the two it beat were never compared
    final first = j.withDay(const JudgedDay(100, []), old: tue);
    expect(keys(biggestOf(first.days, first.duels)), ['c', 'd']);
  });

  test('best of three', () {
    const names = ['Jase', 'Matt'];
    // Jase has the most fish, Matt the biggest and the most big ones
    final s = standings(names, {'Jase': 14, 'Matt': 11}, [tue, thu], const [Duel('d', 'a')]);
    expect((s.mostFish, s.biggestFish, s.mostBig), (0, 1, 1));
    expect(s.won, [1, 2]);
    expect(s.leader, 1);
    // nothing judged: the most fish still leads
    expect(standings(names, {'Jase': 14, 'Matt': 11}, [], []).leader, 0);
    // a tie goes to nobody, and one each is level
    final level = standings(names, {'Jase': 5, 'Matt': 3}, [tue, wed], const [Duel('c', 'a')]);
    expect((level.mostFish, level.biggestFish, level.mostBig), (0, 1, 1));
    final tie = standings(names, {'Jase': 5, 'Matt': 3}, [tue], const []);
    expect((tie.mostFish, tie.biggestFish, tie.mostBig, tie.leader), (0, 0, null, 0));
    final shared = standings(names, {'Jase': 5, 'Matt': 5}, [tue, wed], const [Duel('a', 'c', draw: true)]);
    expect((shared.biggestFish, shared.mostBig, shared.leader), (null, 1, 1));
    expect(standings(names, {}, [none], []).leader, null);
    // two days' biggest still to meet: nobody has it yet
    expect(standings(names, {'Jase': 5}, [tue, wed], []).biggest, isEmpty);
  });

  test('comes back the same after saving', () {
    final j = Judging([tue, none], const [Duel('a', 'c'), Duel('a', 'd', draw: true)]);
    final raw = jsonEncode(j.toJson());
    expect(jsonEncode(Judging.fromJson(jsonDecode(raw) as Map<String, Object?>).toJson()), raw);
  });
}
