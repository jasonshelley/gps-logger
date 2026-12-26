import 'dart:io';

import 'package:catch_log/core/replay_link.dart';
import 'package:catch_log/core/score_card.dart';
import 'package:catch_log/ui/score_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/sample_session.dart';

ReplaySession _session(List<int> who) {
  final t0 = DateTime.utc(2026, 12, 13);
  return ReplaySession(
    start: t0,
    utcOffset: const Duration(hours: 11),
    anglers: const ['Jase', 'Matt'],
    points: const [],
    catches: [for (var i = 0; i < who.length; i++) ReplayCatch(who[i], t0.add(Duration(minutes: i)))],
  );
}

void main() {
  test('the result matches the replay page', () {
    expect(summarise(_session([0, 1, 1])).headline, 'Matt takes it');
    expect(summarise(_session([0, 1, 1])).scores, [1, 2]);
    expect(summarise(_session([0, 1])).headline, 'A draw');
    expect(summarise(_session([0, 1])).winner, -1);
    expect(summarise(_session([])).headline, 'No fish today');
  });

  testWidgets('draws a square PNG of a real-sized session', (tester) async {
    final font = FontLoader('Fredoka')..addFont(rootBundle.load('assets/fonts/Fredoka.ttf'));
    await font.load();
    final (pts, catches) = sampleSession();
    final s = replaySessionFrom(points: pts, catches: catches, anglers: const ['Jase', 'Matt']);
    final png = await tester.runAsync(() => renderScoreCard(s, day: 'Sunday 13 December', sub: '6:05 am to 11:02 am · 18.1 km on the water'));
    expect(png, isNotNull);
    expect(png!.sublist(1, 4), 'PNG'.codeUnits);
    final out = Platform.environment['SCORE_CARD_OUT'];
    if (out != null) File(out).writeAsBytesSync(png);
  });
}
