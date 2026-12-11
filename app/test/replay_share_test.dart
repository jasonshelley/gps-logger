import 'dart:math' as math;

import 'package:catch_log/core/log_csv.dart';
import 'package:catch_log/core/replay_link.dart';
import 'package:catch_log/core/replay_share.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/sample_session.dart';

void main() {
  final (pts, catches) = sampleSession();
  final long = replayLink(replaySessionFrom(points: pts, catches: catches, anglers: const ['Jase', 'Matt']));

  test('the sample session fits under is.gd\'s limit', () {
    expect(long.length, lessThan(shortenerMaxLength));
  });

  test('asks is.gd for a short link, with the # part encoded', () async {
    late Uri asked;
    final client = MockClient((r) async {
      asked = r.url;
      return http.Response('{ "shorturl": "https://is.gd/i18KBy" }', 200);
    });
    expect(await shortenLink(long, client: client), 'https://is.gd/i18KBy');
    expect(asked.host, 'is.gd');
    expect(asked.queryParameters['url'], long);
    expect(asked.toString(), isNot(contains('#')));
  });

  test('an is.gd error comes back as a message', () async {
    final client = MockClient((_) async => http.Response('{ "errorcode": 1, "errormessage": "Please specify a valid URL" }', 200));
    expect(() => shortenLink(long, client: client), throwsA(isA<ReplayShareException>()));
  });

  test('a long busy day is thinned harder until it fits', () {
    // Ten hours of 15 m wobble every second: about 56,000 characters at the normal thinning.
    final r = math.Random(1);
    var lat = -37.76, lon = 148.98;
    final t0 = DateTime.utc(2026, 12, 12, 19);
    final busy = <TrackPoint>[];
    for (var i = 0; i < 10 * 3600; i++) {
      lat += (r.nextDouble() - .5) * 3e-4;
      lon += (r.nextDouble() - .5) * 3e-4;
      busy.add(TrackPoint(time: t0.add(Duration(seconds: i)), lat: lat, lon: lon));
    }
    final link = replayLinkWithin(points: busy, catches: catches, anglers: const ['Jase', 'Matt'], maxLength: shortenerMaxLength);
    expect(link.length, lessThanOrEqualTo(shortenerMaxLength));
  });

  test('a link over the limit isn\'t sent', () async {
    final client = MockClient((_) async => fail('should not be called'));
    expect(() => shortenLink('https://x/#${'a' * 5000}', client: client), throwsA(isA<ReplayShareException>()));
  });
}
