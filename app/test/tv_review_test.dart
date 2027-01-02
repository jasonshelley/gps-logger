import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:catch_log/core/drifts.dart';
import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/review_server.dart';
import 'package:catch_log/core/trips.dart';
import 'package:catch_log/core/ways.dart';
import 'package:catch_log/data/repository.dart';
import 'package:catch_log/data/tv_review.dart';
import 'package:catch_log/ui/map_style.dart';
import 'package:flutter_test/flutter_test.dart';

/// A made-up session of [minutes], a point every 30 s heading north, with catches
/// at (angler, minute).
TripData session(DateTime start,
    {double lat = -20, double lon = 150, int minutes = 60, List<(String, int)> catches = const []}) {
  final pts = [
    for (var i = 0; i <= minutes * 2; i++)
      TrackPoint(time: start.add(Duration(seconds: 30 * i)), lat: lat + i * 2e-4, lon: lon),
  ];
  final evs = [
    for (final (a, m) in catches) CatchEvent(angler: a, time: start.add(Duration(minutes: m)), lat: lat, lon: lon),
  ];
  final stats = computeTripStats(pts, evs);
  return TripData(
      Trip(stats.startMs, stats), pts, [for (final (i, e) in evs.indexed) StoredCatch(i + 1, e)]);
}

void main() {
  final day = DateTime.utc(2026, 3, 9, 21); // 7 am where these sessions are (no daylight saving)
  const home = HomeSetting(lat: -38, lon: 145);

  group('which sessions make a trip', () {
    List<int> ids(List<Trip> l) => [for (final t in l) t.id];
    final am = session(day).trip;
    final pm = session(day.add(const Duration(hours: 8))).trip;
    final third = session(day.add(const Duration(days: 2))).trip;
    final later = session(day.add(const Duration(days: 8))).trip;
    final elsewhere = session(day.add(const Duration(days: 1)), lat: -30).trip;
    final all = [later, elsewhere, third, pm, am]; // newest first, as the repository gives them

    test('away: near each other, with no break over three days', () {
      expect(ids(tripGroup(all, pm, home)), ids([am, pm, third]));
      expect(ids(tripGroup(all, later, home)), ids([later]));
      expect(ids(tripGroup(all, elsewhere, home)), ids([elsewhere]));
    });

    test('at home: the same day only', () {
      const here = HomeSetting(lat: -20, lon: 150);
      expect(ids(tripGroup(all, am, here)), ids([am, pm]));
      expect(ids(tripGroup(all, elsewhere, here)), ids([elsewhere]));
    });

    test('no home set: by place and time', () {
      expect(ids(tripGroup(all, am, null)), ids([am, pm, third]));
      expect(ids(tripGroup(all, am, const HomeSetting.cleared())), ids([am, pm, third]));
    });

    test('fishing the same water every other day stops at two weeks either side', () {
      final many = [for (var i = 0; i < 40; i++) session(day.add(Duration(days: 2 * i))).trip];
      expect(tripGroup(many, many[20], null).length, 15);
    });
  });

  test('two anglers in button order, the rest named with their fish', () {
    expect(reviewAnglers(['Jase', 'Matt'], {'Matt': 2}).$1, ['Jase', 'Matt']);
    final (two, left) = reviewAnglers(['Jase', 'Matt', 'Al'], {'Al': 4, 'Matt': 5, 'Jase': 1, 'Pete': 0});
    expect(two, ['Matt', 'Al']);
    expect(left, [('Jase', 1)]);
    expect(reviewAnglers(['Jase'], {}).$1, ['Jase', 'Nobody']);
  });

  test('the page gets the track, catches and photos back exactly', () {
    final d = session(day, catches: [('Matt', 10), ('Pete', 15), ('Jase', 20), ('Jase', 20)]);
    final other = session(day.add(const Duration(hours: 5)));
    int ms(int minute) => day.add(Duration(minutes: minute)).millisecondsSinceEpoch;
    final data = reviewData(
      open: other,
      group: [d, other],
      all: [other.trip, d.trip, session(DateTime(2025, 3, 10).toUtc()).trip],
      names: ['Jase', 'Matt'],
      home: null,
      now: DateTime(2026, 5),
      photos: [ReviewPhoto(ms(30), 'p/1'), ReviewPhoto(ms(-4), 'p/0'), ReviewPhoto(ms(89), 'p/2'), ReviewPhoto(ms(200), 'p/3')],
      ways: {
        d.trip.id: [Way(day.millisecondsSinceEpoch, By.car), Way(ms(10), By.boat)]
      },
    )!;
    expect([data['cur'], data['year'], data['now']], [1, 2026, 2026]);
    expect(data['left'], [
      ['Pete', 1]
    ]);
    expect((data['season'] as List).length, 2, reason: 'last year stays out');
    final s = (data['sessions'] as List).first as Map;
    expect(s['start'], day.millisecondsSinceEpoch ~/ 1000);
    expect(s['catches'], [1, 600, 0, 600, 0, 0]);
    expect(s['by'], [
      [0, 1],
      [600, 0],
    ]);
    expect(s['photos'], [
      [-240, 'p/0'],
      [1800, 'p/1'],
      [5340, 'p/2'],
    ]);
    final pts = s['pts'] as List<int>;
    var (t, la, lo) = (0, 0, 0);
    for (var i = 0; i < pts.length; i += 3) {
      (t, la, lo) = (t + pts[i], la + pts[i + 1], lo + pts[i + 2]);
    }
    expect([t, la, lo], [3600, ((-20 + 120 * 2e-4) * 1e5).round(), 15000000]);
  });

  test('the page is told where the drifts are, and has a point at each end', () {
    // away at speed, 20 minutes at a crawl, and off again, every second
    final pts = <TrackPoint>[];
    var lat = -20.0;
    for (var s = 0; s <= 1440; s++) {
      pts.add(TrackPoint(time: day.add(Duration(seconds: s)), lat: lat, lon: 150));
      lat += (s < 120 || s >= 1320 ? 6 : .3) / 111320;
    }
    final d = TripData(Trip(day.millisecondsSinceEpoch, computeTripStats(pts, const [])), pts, const []);
    final s = (reviewData(open: d, group: [d], all: [d.trip], names: ['Jase', 'Matt'], home: null)!['sessions'] as List).single as Map;
    final f = findDrifts(pts, const []).single;
    expect(s['drifts'], [
      [f.i0, f.i1]
    ]);
    final secs = <int>{}, p = s['pts'] as List<int>;
    for (var i = 0, t = 0; i < p.length; i += 3) {
      secs.add(t += p[i]);
    }
    expect(secs, containsAll([f.i0, f.i1]));
    expect(secs.length, lessThan(pts.length ~/ 3), reason: 'still thinned');
  });

  test('no track, nothing to show', () {
    final d = session(day);
    final bare = TripData(d.trip, const [], const []);
    expect(reviewData(open: bare, group: [bare], all: [d.trip], names: ['Jase', 'Matt'], home: null), isNull);
  });

  test("the page's marks are all filled, and a name can't break out of it", () {
    final asset = File('assets/review/index.html').readAsStringSync();
    final page = reviewPage(asset,
        ground: File('assets/review/ground.json').readAsStringSync(), font: [1, 2, 3], data: {'anglers': ['</script>', r'$1']});
    expect(RegExp('@@[A-Z]+@@').hasMatch(page), isFalse);
    expect('</script>'.allMatches(page).length, '</script>'.allMatches(asset).length);
    expect(page, contains(r'$1'));
    expect(page, contains('const TILES=null;'));
    expect(reviewPage(asset, ground: '{}', font: const [], data: null, tiles: reviewTiles),
        contains('const TILES={"url":"https://'));
    expect(page, contains('BEDS=[]'), reason: 'no pictures of the bottom unless given');
    expect(reviewPage(asset, ground: '{}', beds: '[{"src":"bed-x.webp"}]', font: const [], data: null), contains('BEDS=[{"src":"bed-x.webp"}]'));
  });

  test('every picture of the bottom is there, credited, and one the server gives', () {
    final beds = jsonDecode(File('assets/review/beds.json').readAsStringSync()) as List;
    expect(beds, isNotEmpty);
    for (final b in beds.cast<Map<String, dynamic>>()) {
      final src = b['src'] as String;
      expect(ReviewServer.bed.hasMatch(src), isTrue, reason: src);
      expect(File('assets/review/$src').existsSync(), isTrue, reason: src);
      final box = (b['box'] as List).cast<num>();
      expect(box[0] < box[2] && box[1] < box[3], isTrue, reason: src);
      expect(b['credit'], contains('Copernicus Sentinel data'), reason: 'the licence asks for it');
    }
  });

  group('when a photo was taken', () {
    test('from the file name', () {
      expect(photoTaken('20230224_065417.jpg'), DateTime(2023, 2, 24, 6, 54, 17));
      expect(photoTaken('IMG_20230224_065417_1.jpg'), DateTime(2023, 2, 24, 6, 54, 17));
      expect(photoTaken('20231341_996699.jpg'), isNull);
      expect(photoTaken('holiday.jpg'), isNull);
    });
  });

  group('the server', () {
    late ReviewServer s;
    final client = HttpClient();
    setUp(() async => s = await ReviewServer.start(
        page: () => 'the page', photo: (i) async => i == 0 ? Uint8List.fromList([1, 2]) : null,
        script: (name) => File('assets/review/$name').readAsBytes(),
        voice: (session, line) async => session == 1 && line == 2 ? Uint8List.fromList([3, 4]) : null,
        port: 0));
    tearDown(() => s.close());
    Future<(int, List<int>)> get(String url) async {
      final r = await (await client.getUrl(Uri.parse(url))).close();
      return (r.statusCode, await r.expand((b) => b).toList());
    }

    test('gives the page and its photos behind the code', () async {
      final (status, body) = await get(s.localUrl);
      expect([status, utf8.decode(body)], [200, 'the page']);
      expect((await get(s.urlOn('127.0.0.1'))).$1, 200, reason: 'typed without the last slash');
      final (ok, photo) = await get('${s.localUrl}p/0');
      expect([ok, photo], [200, [1, 2]]);
      for (final bad in ['${s.localUrl}p/7', '${s.localUrl}p/x', '${s.localUrl}q', 'http://127.0.0.1:${s.port}/', 'http://127.0.0.1:${s.port}/1']) {
        expect((await get(bad)).$1, 404, reason: bad);
      }
    });

    test("gives the commentator's lines", () async {
      final r = await (await client.getUrl(Uri.parse('${s.localUrl}v/1/2'))).close();
      expect([r.statusCode, r.headers.contentType?.mimeType], [200, 'audio/wav']);
      expect(await r.expand((b) => b).toList(), [3, 4]);
      for (final bad in ['v/1/3', 'v/x/2', 'v/1', 'v/1/2/3']) {
        expect((await get('${s.localUrl}$bad')).$1, 404, reason: bad);
      }
      expect((await get('http://127.0.0.1:${s.port}/1/v/1/2')).$1, 404, reason: 'behind the code too');
    });

    test("gives the page's scripts, and no other file", () async {
      for (final name in ReviewServer.scripts) {
        final r = await (await client.getUrl(Uri.parse('${s.localUrl}$name'))).close();
        expect([r.statusCode, r.headers.contentType?.mimeType], [200, 'text/javascript'], reason: name);
        expect((await r.expand((b) => b).toList()).length, File('assets/review/$name').lengthSync());
      }
      expect((await get('${s.localUrl}ground.json')).$1, 404);
      expect((await get('http://127.0.0.1:${s.port}/1/rocks.js')).$1, 404, reason: 'behind the code too');
    });

    test('gives the pictures of the bottom, and nothing that only looks like one', () async {
      final r = await (await client.getUrl(Uri.parse('${s.localUrl}bed-bemm-2023.webp'))).close();
      expect([r.statusCode, r.headers.contentType?.mimeType], [200, 'image/webp']);
      expect((await r.expand((b) => b).toList()).length, File('assets/review/bed-bemm-2023.webp').lengthSync());
      for (final bad in ['beds.json', 'bed-..%2Findex.webp', 'bed-bemm-2023.webp.html']) {
        expect((await get('${s.localUrl}$bad')).$1, 404, reason: bad);
      }
    });

    test('every script the page asks for is one the server gives', () {
      final asked = <String>{};
      void read(String name) {
        for (final m in RegExp(r"(?:from |import\()'\./([^']+)'").allMatches(File('assets/review/$name').readAsStringSync())) {
          if (asked.add(m.group(1)!)) read(m.group(1)!);
        }
      }

      read('index.html');
      expect(asked, ReviewServer.scripts);
    });

    test('answers other devices only once shared, and stops after too many wrong codes', () async {
      final lan = [
        for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
          for (final a in i.addresses) if (!a.isLoopback) a.address,
      ].firstOrNull;
      if (lan == null) return markTestSkipped('no network here');
      final url = s.urlOn(lan);
      expect((await get(url)).$1, 403);
      s.shared = true;
      expect((await get(url)).$1, 200);
      for (var i = 0; i < 30; i++) {
        await get('http://$lan:${s.port}/12$i');
      }
      expect(s.shared, isFalse);
      expect((await get(url)).$1, 403);
    });
  });
}
