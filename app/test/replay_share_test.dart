import 'dart:convert';

import 'package:catch_log/core/replay_link.dart';
import 'package:catch_log/core/replay_share.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/sample_session.dart';

void main() {
  final (pts, catches) = sampleSession();
  final session = replaySessionFrom(points: pts, catches: catches, anglers: const ['Jase', 'Matt']);

  test('stores the session as a secret gist and links to its id', () async {
    late Map<String, dynamic> sent;
    late http.Request req;
    final client = MockClient((r) async {
      req = r;
      sent = jsonDecode(r.body) as Map<String, dynamic>;
      return http.Response(jsonEncode({'id': 'aa5a315d61ae9438b18d'}), 201);
    });
    final link = await shortReplayLink(session, 'tok', client: client, title: 'Sunday 13 December');
    expect(link, 'https://jasonshelley.github.io/gps-logger/r/#g.aa5a315d61ae9438b18d');
    expect(req.url.toString(), 'https://api.github.com/gists');
    expect(req.headers['Authorization'], 'Bearer tok');
    expect(sent['public'], false);
    final content = (sent['files'] as Map)[replayGistFile]['content'] as String;
    expect(decodeReplay(content).catches.length, catches.length);
  });

  test('a refused token says so', () async {
    final client = MockClient((_) async => http.Response('{"message":"Bad credentials"}', 401));
    expect(() => shortReplayLink(session, 'bad', client: client), throwsA(isA<ReplayShareException>()));
  });
}
