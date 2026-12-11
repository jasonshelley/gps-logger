import 'dart:convert';

import 'package:http/http.dart' as http;

import 'replay_link.dart';

/// Short replay links (docs/replay.md): the packed session goes into a secret
/// gist on Jason's GitHub account, and the link carries only the gist's id
/// after '#g.'. Secret gists aren't listed or searchable; anyone with the id
/// can open one, the same as anyone with the long link.
const String shortReplayBase = 'https://jasonshelley.github.io/gps-logger/r/';

/// The file name inside the gist; web/replay/index.html reads the same one.
const String replayGistFile = 'replay.txt';

class ReplayShareException implements Exception {
  ReplayShareException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Stores [session] as a secret gist and returns the short link.
Future<String> shortReplayLink(ReplaySession session, String token, {http.Client? client, String title = 'Fishing replay'}) async {
  final c = client ?? http.Client();
  try {
    final res = await c
        .post(
          Uri.parse('https://api.github.com/gists'),
          headers: {
            'Authorization': 'Bearer $token',
            'Accept': 'application/vnd.github+json',
            'X-GitHub-Api-Version': '2022-11-28',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'description': 'Catch Log: $title',
            'public': false,
            'files': {
              replayGistFile: {'content': encodeReplay(session)},
            },
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw ReplayShareException("GitHub didn't accept the token for short links. Check it in Settings.");
    }
    if (res.statusCode != 201) {
      throw ReplayShareException("GitHub couldn't store the replay (${res.statusCode}).");
    }
    final id = (jsonDecode(res.body) as Map<String, dynamic>)['id'] as String?;
    if (id == null || !RegExp(r'^[0-9a-f]+$').hasMatch(id)) {
      throw ReplayShareException('GitHub gave back an unexpected answer.');
    }
    return '$shortReplayBase#g.$id';
  } finally {
    if (client == null) c.close();
  }
}
