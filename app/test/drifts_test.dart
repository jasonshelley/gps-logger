import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:catch_log/core/drifts.dart';
import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/ways.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The sample trip from the replay page, with the drifts the page finds in it
  // (made by running the page's own prepare()), so the app and page agree.
  test('finds the same drifts as the replay page', () {
    final j = jsonDecode(File('test/fixtures/drifts_sample.json').readAsStringSync()) as Map<String, dynamic>;
    final start = j['start'] as int;
    final pts = [
      for (final p in j['pts'] as List)
        TrackPoint(
          time: DateTime.fromMillisecondsSinceEpoch((start + (p[0] as num).toInt()) * 1000, isUtc: true),
          lat: (p[1] as num).toDouble(),
          lon: (p[2] as num).toDouble(),
        )
    ];
    final catches = [for (final c in j['catches'] as List) (start + (c as num).toInt()) * 1000];
    final got = [for (final d in findDrifts(pts, catches)) [d.i0, d.i1]];
    expect(got, j['drifts']);
    expect(findDrifts(pts, catches, ways: [Way(pts.first.t, By.car)]), isEmpty, reason: 'waiting in the car');
  });

  // out at speed, 10 minutes of drifting, a slow motor of [moveS] seconds at
  // [moveMs] m/s, 10 more minutes of drifting, and off again
  List<Drift> withMove({required int every, int moveS = 30, double moveMs = 1.6, List<int> fishAt = const []}) {
    final t0 = DateTime.utc(2026, 12, 28);
    var lat = -37.6;
    final pts = <TrackPoint>[];
    for (var s = 0; s <= 120 + 600 + moveS + 600 + 120; s++) {
      if (s % every == 0) pts.add(TrackPoint(time: t0.add(Duration(seconds: s)), lat: lat, lon: 149.5));
      final moving = s >= 720 && s < 720 + moveS;
      lat += (s < 120 || s >= 1320 + moveS ? 6 : moving ? moveMs : .3) / 111320;
    }
    return findDrifts(pts, [for (final s in fishAt) t0.millisecondsSinceEpoch + s * 1000]);
  }

  for (final every in [1, 6]) {
    test('a slow motor to adjust position splits a drift, a fix every $every s', () {
      final t0 = DateTime.utc(2026, 12, 28).millisecondsSinceEpoch;
      final d = withMove(every: every);
      expect(d, hasLength(2));
      expect((d[0].endMs - t0) / 1000, closeTo(720, 12));
      expect((d[1].startMs - t0) / 1000, closeTo(750, 12));
    });
    test('drifting a bit faster or a short nudge does not, a fix every $every s', () {
      expect(withMove(every: every, moveMs: .55), hasLength(1));
      expect(withMove(every: every, moveS: 5), hasLength(1));
    });
    test('nor does a move with a fish in it, a fix every $every s', () {
      expect(withMove(every: every, fishAt: [735]), hasLength(1));
    });
  }

  // Jason, 2026-12-30: "The end of the track includes part of the next track."
  group('a drift ends where the next move begins, and keeps the hook at its start', () {
    // away at speed, round in a hook, 10 minutes of drifting north, a turn east
    // at [turnMs] m/s for 20 s, and off
    (int, int) ends(int every, {double turnMs = .8, List<int> fishAt = const []}) {
      final t0 = DateTime.utc(2026, 12, 28);
      var x = 0.0, y = 0.0;
      final pts = <TrackPoint>[];
      for (var s = 0; s <= 890; s++) {
        if (s % every == 0) {
          pts.add(TrackPoint(time: t0.add(Duration(seconds: s)), lat: -37.6 + y / 111320, lon: 149.5 + x / 88200));
        }
        final (dx, dy) = s < 120
            ? (6.0, 0.0)
            : s < 150
                ? (.5, .1) // the hook
                : s < 750
                    ? (0.0, .3)
                    : s < 770
                        ? (turnMs, 0.0)
                        : (6.0, 0.0);
        x += dx;
        y += dy;
      }
      final d = findDrifts(pts, [for (final s in fishAt) t0.millisecondsSinceEpoch + s * 1000]).single;
      return ((d.startMs - t0.millisecondsSinceEpoch) ~/ 1000, (d.endMs - t0.millisecondsSinceEpoch) ~/ 1000);
    }

    for (final every in [1, 6]) {
      test('a fix every $every s', () {
        final (start, end) = ends(every);
        expect(start, closeTo(120, 12));
        expect(end, closeTo(750, 8));
        // no faster than it drifted, but another way
        expect(ends(every, turnMs: .3).$2, closeTo(750, 8));
      });
    }

    test('a fish just before the end does not hold on to the move after it', () {
      expect(ends(6, fishAt: [745]).$2, closeTo(750, 8));
    });
  });

  test('a stretch on foot is a line, and standing still does not scribble', () {
    // Jason, 2026-12-31: "I'd like the walking to be lines rather than dots."
    final t0 = DateTime.utc(2026, 12, 28);
    final pts = <TrackPoint>[];
    var y = 0.0;
    for (var s = 0; s <= 500; s++) {
      // the car, a walk of 100 m, ten steps back and forth for 5 minutes, the boat
      final wander = s >= 200 && s < 500 ? 3 * math.sin(s / 4) : 0.0;
      pts.add(TrackPoint(time: t0.add(Duration(seconds: s)), lat: -37.6 + (y + wander) / 111320, lon: 149.5));
      y += s < 100 ? 12 : (s < 200 ? 1 : 0);
    }
    final none = List.filled(pts.length, false);
    final ways = [Way(pts[0].t, By.car), Way(pts[100].t, By.foot), Way(pts[450].t, By.boat)];
    final l = walkLines(pts, ways, none).single;
    expect([l.first, l.last], [100, 450]);
    expect(l.length, inInclusiveRange(12, 16));
    expect(walkLines(pts, const [], none), isEmpty, reason: "the boat when it isn't known");
    // and there are no dots on it
    final dots = trackDots(pts, [for (var i = 0; i < pts.length; i++) i > l.first && i <= l.last], 5);
    expect(dots.where((d) => d.t > pts[100].t && d.t < pts[450].t), isEmpty);
  });

  test('no drifts in a short track', () {
    expect(findDrifts(const [], const []), isEmpty);
  });

  // Logged each second, and every six seconds as the old logger did.
  for (final every in [1, 6]) {
    test('dots thin out by level and never pile up, a fix every $every s', () {
      // a straight run at 7 m a second, then sitting still
      final t0 = DateTime.utc(2026, 12, 28);
      TrackPoint at(int s) =>
          TrackPoint(time: t0.add(Duration(seconds: s)), lat: -37.6 + (s < 600 ? s : 600) * 7 / 111320, lon: 149.5);
      final pts = [for (var s = 0; s <= 900; s += every) at(s)];
      final dots = trackDots(pts, List.filled(pts.length, false), 10);
      expect(dots.last.t, lessThanOrEqualTo(t0.millisecondsSinceEpoch + 600000)); // none while still
      for (final l in [0, 2, 4]) {
        final shown = [for (final d in dots) if (d.level >= l) d];
        expect(shown.length, 4200 ~/ (10 << l) + 1);
        for (var k = 1; k < shown.length; k++) {
          expect((shown[k].lat - shown[k - 1].lat) * 111320, closeTo(10.0 * (1 << l), .1));
        }
      }
    });
  }

  test('a drift has no dots', () {
    final t0 = DateTime.utc(2026, 12, 28);
    final pts = [
      for (var s = 0; s < 100; s++) TrackPoint(time: t0.add(Duration(seconds: s)), lat: -37.6 + s * 7 / 111320, lon: 149.5)
    ];
    final dots = trackDots(pts, [for (var s = 0; s < 100; s++) s > 40 && s <= 60], 10);
    int sec(TrackDot d) => (d.t - t0.millisecondsSinceEpoch) ~/ 1000;
    expect(dots.where((d) => sec(d) >= 41 && sec(d) < 60), isEmpty);
    expect(dots.where((d) => sec(d) >= 60), isNotEmpty);
  });
}
