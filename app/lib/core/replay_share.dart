import 'dart:convert';

import 'package:http/http.dart' as http;

/// Short replay links (docs/replay.md): the long link, which carries the
/// whole session after '#', goes through the is.gd shortener, so Matt gets
/// something like is.gd/i18KBy. Jason chose this on 2026-12-11 over a gist
/// (which needed a GitHub token): he doesn't mind is.gd holding a copy.
/// is.gd takes links up to 5,000 characters, and a five-hour day is about 3,600.
const int shortenerMaxLength = 5000;

class ReplayShareException implements Exception {
  ReplayShareException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The short form of [longLink] from is.gd.
Future<String> shortenLink(String longLink, {http.Client? client}) async {
  if (longLink.length > shortenerMaxLength) {
    throw ReplayShareException('This session is too long to shorten.');
  }
  final c = client ?? http.Client();
  try {
    final res = await c
        .get(Uri.https('is.gd', '/create.php', {'format': 'json', 'url': longLink}))
        .timeout(const Duration(seconds: 15));
    final body = res.statusCode == 200 ? jsonDecode(res.body) : null;
    final short = body is Map ? body['shorturl'] : null;
    if (short is String && short.startsWith('https://is.gd/')) return short;
    final why = body is Map ? body['errormessage'] : null;
    throw ReplayShareException(why is String ? "is.gd couldn't shorten it: $why" : "is.gd couldn't shorten it (${res.statusCode}).");
  } finally {
    if (client == null) c.close();
  }
}
