import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/replay_link.dart';
import 'package:catch_log/core/ways.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/sample_session.dart';

void main() {
  test('a five-hour session packs into a short link and reads back', () {
    final (pts, catches) = sampleSession();
    final s = replaySessionFrom(points: pts, catches: catches, anglers: const ['Jase', 'Matt']);
    final data = encodeReplay(s);
    expect(data.length, lessThan(20000), reason: 'iMessage and Safari handle this easily');
    expect(data, matches(RegExp(r'^[A-Za-z0-9_-]+$')));

    final back = decodeReplay(data);
    expect(back.anglers, ['Jase', 'Matt']);
    expect(back.start, s.start);
    expect(back.utcOffset, s.utcOffset);
    expect(back.points.length, s.points.length);
    for (var i = 0; i < s.points.length; i += 97) {
      expect(back.points[i].time, DateTime.fromMillisecondsSinceEpoch(s.points[i].time.millisecondsSinceEpoch ~/ 1000 * 1000, isUtc: true));
      expect(back.points[i].lat, closeTo(s.points[i].lat, 1e-5));
      expect(back.points[i].lon, closeTo(s.points[i].lon, 1e-5));
    }
    expect([for (final c in back.catches) back.anglers[c.angler]], [for (final c in catches) c.angler]);
  });

  test('car, on foot or boat goes along, on the end, and links from before still read', () {
    final (pts, catches) = sampleSession();
    final ways = [Way(pts.first.t, By.car), Way(pts[301].t, By.boat), Way(pts[9001].t, By.foot)];
    ReplaySession made(List<Way> w) => replaySessionFrom(points: pts, catches: catches, anglers: const ['Jase', 'Matt'], ways: w);
    final back = decodeReplay(encodeReplay(made(ways)));
    expect([for (final w in back.ways) (w.t ~/ 1000, w.by)], [for (final w in ways) (w.t ~/ 1000, w.by)]);
    expect(back.points.map((p) => p.time.millisecondsSinceEpoch ~/ 1000), contains(pts[301].t ~/ 1000));
    expect(back.catches.length, catches.length);
    expect(decodeReplay(encodeReplay(made(const []))).ways, isEmpty);
  });

  test('thinning keeps the ends and drops wobble within 10 m', () {
    final t0 = DateTime.utc(2026);
    final pts = [
      for (var i = 0; i < 20; i++) TrackPoint(time: t0.add(Duration(seconds: i)), lat: -37.79, lon: 148.91 + (i.isEven ? 0 : 2e-5)),
    ];
    final thin = thinTrack(pts);
    expect(thin.first.time, pts.first.time);
    expect(thin.last.time, pts.last.time);
    expect(thin.length, 2);
  });

  test('catches without a time are left out; unknown anglers are added', () {
    final t0 = DateTime.utc(2026);
    final s = replaySessionFrom(
      points: [TrackPoint(time: t0, lat: 0, lon: 0)],
      catches: [CatchEvent(angler: 'Jase'), CatchEvent(angler: 'Sam', time: t0)],
      anglers: const ['Jase', 'Matt'],
    );
    expect(s.anglers, ['Jase', 'Matt', 'Sam']);
    expect(s.catches.single.angler, 2);
  });
}
