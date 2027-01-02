import 'dart:typed_data';

import 'package:catch_log/core/commentary.dart';
import 'package:catch_log/core/drifts.dart';
import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/trips.dart';
import 'package:catch_log/core/ways.dart';
import 'package:catch_log/data/repository.dart';
import 'package:catch_log/data/review_bottom.dart';
import 'package:catch_log/data/tv_review.dart';
import 'package:catch_log/data/voice.dart';
import 'package:flutter_test/flutter_test.dart';

const _lat = -20.0, _lon = 150.0, _m = 1 / 111320; // a degree of latitude per metre

/// A made-up morning on open water: from the ramp out to each drift in turn,
/// (metres north of the ramp, minutes), and back. Fish are (angler, minutes in).
Session made(DateTime day,
    {List<(double, int)> drifts = const [(2000, 20)], List<(String, double)> fish = const [], double kmh = 1, double? kn, double from = 45}) {
  final start = DateTime.utc(day.year, day.month, day.day, 7), p = <TrackPoint>[], d = <Drift>[];
  var t = 0.0, at = 0.0;
  void go(double to, double speed) {
    final n = ((to - at).abs() / (speed / 3.6) / 10).ceil();
    for (var i = 1; i <= n; i++) {
      p.add(TrackPoint(time: start.add(Duration(milliseconds: ((t + i * 10) * 1000).round())), lat: _lat + (at + (to - at) * i / n) * _m, lon: _lon));
    }
    t += n * 10;
    at = to;
  }

  p.add(TrackPoint(time: start, lat: _lat, lon: _lon));
  for (final (north, min) in drifts) {
    go(north, 20);
    final a = p.length - 1;
    go(north + kmh * 1000 * min / 60, kmh);
    d.add(Drift(a, p.length - 1, p[a].t, p.last.t));
  }
  if (drifts.isEmpty) go(300, 5);
  go(0, 20);
  return Session(
    points: p,
    catches: [for (final (who, min) in fish) (start.add(Duration(seconds: (min * 60).round())).millisecondsSinceEpoch, who)],
    drifts: d,
    at: (ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
    launchMs: p.first.t,
    wind: kn == null ? null : (_) => (kn: kn, from: from),
  );
}

const _two = ['Jase', 'Matt'];
List<String> texts(List<Line> l) => [for (final x in l) x.text];

void main() {
  final day = DateTime.utc(2026, 3, 9); // a Monday

  test('the start: where, when, the wind, and how far from the ramp', () {
    final l = texts(commentary(made(day, kn: 10.8), anglers: _two, place: 'Somewhere'));
    expect(l.first, 'Somewhere, Monday morning, the ninth of March. About twenty kilometres an hour of wind, from the north east.');
    expect(l[1], 'First stop, about two kilometres from the ramp.');
    expect(texts(commentary(made(day), anglers: _two)).first, 'Monday morning, the ninth of March.');
  });

  test('every fish gets a remark, and only after it', () {
    final s = made(day, drifts: [(2000, 60), (3500, 40)], fish: [('Jase', 10), ('Matt', 12), ('Matt', 12), ('Jase', 55), ('Matt', 200)]);
    final l = commentary(s, anglers: _two);
    for (final (i, f) in s.fish.indexed) {
      final x = l.where((x) => x.say == Say.always && x.after == i + 1);
      expect(x, hasLength(1), reason: 'fish $i');
      expect(x.single.ms, f.ms);
      expect(x.single.text, contains(f.who));
    }
    for (final x in l) {
      if (x.say == Say.ifTime) expect(x.after, s.fish.where((f) => f.ms < x.ms).length);
      expect(x.text, isNot(contains('about to')));
    }
    // one pressed after the last point still counts
    expect(l.last.say, Say.atTheEnd);
    expect(l.map((x) => x.text), contains('And that was it. Matt three, Jase two.'));
  });

  test('the running score is right, and never the two added together', () {
    final l = texts(commentary(made(day, drifts: [(2000, 60)], fish: [('Jase', 10), ('Matt', 20), ('Jase', 30)]), anglers: _two));
    expect(l, contains('Jase, first of the day.'));
    expect(l, contains("Matt. That's one each."));
    expect(l, contains('Jase. In front now, two to one.'));
  });

  test('a day with no fish', () {
    final l = texts(commentary(made(day, drifts: [(2000, 20), (2100, 20), (2000, 20)]), anglers: _two));
    expect(l, contains('Nothing on that one.'));
    expect(l.last, 'And that was it. Not a fish between them.');
  });

  test('no drifts at all, from the shore say', () {
    final l = texts(commentary(made(day, drifts: [], fish: [('Matt', 2)]), anglers: _two));
    expect(l.last, 'And that was it. Matt one, Jase none.');
  });

  group('with a history', () {
    final before = [
      for (var i = 0; i < 3; i++) made(day.add(Duration(days: i)), drifts: [(2000, 60), (4000, 90)], fish: [('Jase', 10), ('Matt', 14), ('Jase', 20)], kn: 15),
    ];
    final s = made(day.add(const Duration(days: 3)), drifts: [(2000, 60), (4000, 90)], fish: [('Matt', 11), ('Jase', 25)], kmh: .5, kn: 8);

    test('only what was known by then', () {
      final l = commentary(s, earlier: [...before, made(day.add(const Duration(days: 9)), fish: [('Matt', 9)])], anglers: _two), t = texts(l);
      expect(t, contains("Straight to the same water again. Every morning so far, they've started right here."));
      expect(t.where((x) => x.contains('five trips')), isEmpty);
      expect(t.where((x) => x.startsWith('Over all four trips, fish came about')), hasLength(1));
      final ring = l.firstWhere((x) => x.ring != null);
      expect(ring.say, Say.atTheEnd);
      expect(ring.ring!.m, 70);
    });

    test('the time comes up three times at most, and there is no advice', () {
      final t = texts(commentary(s, earlier: before, anglers: _two)).join(' ').replaceAll('kilometres an hour', '');
      expect(RegExp(r"\bminutes?\b|\bhours?\b|Nothing there after|o'clock").allMatches(t).length, lessThanOrEqualTo(3));
      expect(t, isNot(matches(RegExp('next time|should|theory', caseSensitive: false))));
    });
  });

  test('what lies under a drift, from the picture of the bottom', () {
    String? under(double Function(double north) pale) => texts(commentary(made(day), anglers: _two, bottom: (lat, lon) => pale((lat - _lat) / _m)))
        .where((x) => x.startsWith("What they can't see"))
        .firstOrNull;
    expect(under((n) => 1), contains('Pale sand, the whole way along'));
    expect(under((n) => n < 2150 ? 1 : 0), contains('drift off the edge'));
    expect(under((n) => n > 2100 && n < 2200 ? 1 : 0), contains('a bank of sand'));
    expect(under((n) => 0), isNull); // deep, or weed: can't tell
    expect([paleness(0), paleness(18), paleness(128), paleness(222), paleness(255)], [0, 0, closeTo(2 / 3, .001), 1, 1]);
  });

  test('numbers and dates as words', () {
    expect([0, 7, 20, 41, 99, 120].map(number), ['no', 'seven', 'twenty', 'forty-one', 'ninety-nine', '120']);
    expect([1, 12, 14, 20, 21, 23, 30, 31].map(ordinal), ['first', 'twelfth', 'fourteenth', 'twentieth', 'twenty first', 'twenty third', 'thirtieth', 'thirty first']);
    expect(const Line(0, 'Jase four, Jasey two').spoken, 'Jayce four, Jasey two');
  });

  test('what goes to the page', () {
    final s = made(day, drifts: [(2000, 60)], fish: [('Jase', 15), ('Matt', 30)]);
    final ev = [for (final f in s.fish) CatchEvent(angler: f.who, time: DateTime.fromMillisecondsSinceEpoch(f.ms, isUtc: true), lat: f.lat, lon: f.lon)];
    final d = TripData(Trip(1, computeTripStats(s.points, ev)), s.points, [for (final (i, e) in ev.indexed) StoredCatch(i, e)]);
    final t = talkSession(d, _two, [Way(s.startMs + 60000, By.boat)]);
    expect(t.launchMs, s.startMs + 60000);
    final lines = commentary(t, anglers: _two);
    final data = reviewData(open: d, group: [d], all: [d.trip], names: _two, home: null, talk: {1: Talk(lines, s.fish)})!;
    final out = (data['sessions']! as List).single as Map;
    expect(out['lines'], hasLength(lines.length));
    expect((out['lines'] as List).first, [60, lines.first.text, 1, 0]);
    expect([for (final f in out['past'] as List) f[2]], [0, 1]);
    expect(((reviewData(open: d, group: [d], all: [d.trip], names: _two, home: null)!['sessions']! as List).single as Map).containsKey('lines'), isFalse);
  });

  test('the name of the place', () {
    const ground = {'places': [['Near', 150.0, -20.01], ['Nearer', 150.0, -20.005], ['Far', 150.0, -20.2]]};
    expect(placeNear(ground, -20, 150), 'Nearer');
    expect(placeNear(ground, -21, 150), isNull);
    expect(placeNear(null, -20, 150), isNull);
  });

  test('a WAV, without the silence round it', () {
    final x = Float32List(24000)..fillRange(6000, 12000, .5);
    final b = wavOf(x, 24000), d = ByteData.sublistView(b), n = (b.length - 44) ~/ 2;
    expect(String.fromCharCodes(b.sublist(0, 4)), 'RIFF');
    expect(d.getUint32(24, Endian.little), 24000);
    expect(d.getUint32(40, Endian.little), n * 2);
    expect(n, inInclusiveRange(6000, 9000));
    expect(wavOf(Float32List(100), 24000).length, 244);
  });
}
