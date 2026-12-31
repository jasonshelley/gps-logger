import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/shore.dart';
import '../core/ways.dart';
import 'repository.dart';

final _known = <String, List<Way>>{};
Shore? _builtIn;

/// The map of the water under each trip [tripWays] has worked out.
final _shores = <String, Shore>{};

String _keyOf(TripData d) => '${d.trip.id} ${d.track.length} ${d.trip.stats.startMs} ${d.catches.length}';

/// The water under [d], once [tripWays] has it. Null until then.
Shore? knownShore(TripData d) => _shores[_keyOf(d)];

/// How they were getting about through the trip (core/ways.dart). Empty when
/// the shore under it can't be had: no signal, the first time. Every replay
/// shows the boat then.
Future<List<Way>> tripWays(TripData d, http.Client client) async {
  final t = d.track, key = _keyOf(d);
  if (_known[key] case final w?) return w;
  if (t.length < 3) return const [];
  try {
    var shore = _builtIn ??= builtInShore(await rootBundle.loadString('assets/review/ground.json'));
    if (t.any((q) => shore(q.lat, q.lon) == null)) {
      final slow = [for (final q in t) if ((q.speedKmh ?? 0) < 12) (q.lat, q.lon)];
      // every so often through the trip, whatever the speed, finer each round
      final spread = [
        for (var step = t.length ~/ 8; step > 0; step ~/= 2)
          for (var i = 0; i < t.length; i += step) (t[i].lat, t[i].lon)
      ];
      final tiles = await _tiles(client).under([...spread.take(12), ...slow, ...spread]);
      if (tiles == null) return const [];
      shore = tiles;
    }
    _shores[key] = shore;
    return _known[key] = waysOf(t, [for (final c in d.catches) if (c.event.t != null) c.event.t!], shore);
  } catch (_) {
    return const [];
  }
}

ShoreTiles _tiles(http.Client client) {
  Future<File?> file(String name) async {
    try {
      return File(p.join((await getApplicationSupportDirectory()).path, 'shore', name));
    } catch (_) {
      return null; // nowhere to keep it
    }
  }

  return ShoreTiles(
    client: client,
    read: (name) async {
      final f = await file(name);
      return f != null && await f.exists() ? await f.readAsBytes() : null;
    },
    write: (name, b) async {
      final f = await file(name);
      if (f == null) return;
      await f.parent.create(recursive: true);
      // whole or not at all
      await (await File('${f.path}.part').writeAsBytes(b)).rename(f.path);
    },
  );
}
