import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random, max, min;
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../ble/protocol.dart';
import '../core/battery_sets.dart';
import '../core/catch_events.dart';
import '../core/fish_judging.dart';
import '../core/geo.dart';
import '../core/log_csv.dart';
import '../core/crc32.dart';
import '../core/meter.dart';
import '../core/my_maps.dart';
import '../core/place_time.dart';
import '../core/streams.dart';
import '../sync/logger_session.dart' show ReceivedPiece;
import '../core/trips.dart';
import 'trip_game.dart';

class Trip {
  const Trip(this.id, this.stats, {this.source});
  final int id;
  final TripStats stats;

  /// Where an old trip was brought in from; null for the logger's own.
  final OldSource? source;
  bool get old => source != null;
}

class TripData {
  TripData(this.trip, this.points, this.catches);
  final Trip trip;

  /// Every point, as logged.
  final List<TrackPoint> points;
  final List<StoredCatch> catches;

  /// The route to draw and replay: every point as logged, noise and all.
  List<TrackPoint> get track => points;
}

/// A catch as stored, with its database id (used to key photos and conditions).
class StoredCatch {
  const StoredCatch(this.id, this.event);
  final int id;
  final CatchEvent event;
  String get angler => event.angler;
  DateTime? get time => event.time;
}

/// Where an old trip came from: a GPX file has every point's time, a My Maps
/// map only each track's start and length.
enum OldSource { myMaps, gpx }

/// A trip brought in from a GPX file or Google My Maps, as listed in Settings.
class OldTripFile {
  const OldTripFile(this.fileId, {required this.mid, required this.title, required this.start, this.end, this.from});
  final int fileId;
  final String mid;
  final String title;
  final DateTime? start;
  final DateTime? end;

  /// The first point, which says whether another file is the same trip.
  final (double lat, double lon)? from;
}

class ImportResult {
  const ImportResult({
    required this.alreadyHad,
    required this.newPoints,
    required this.newCatches,
    required this.undatedCatches,
    required this.badLines,
    required this.tripIds,
  });

  /// The exact same file (name and CRC) was imported before.
  final bool alreadyHad;
  final int newPoints;
  final int newCatches;
  final int undatedCatches;
  final int badLines;

  /// Trips that now contain this file's records.
  final Set<int> tripIds;
}

/// Everything the app stores. Local only: SQLite plus the raw CSV files.
class Repository {
  Repository(this.db, {required this.logDir});

  final Database db;

  /// Where raw CSV files are kept, exactly as received.
  final Directory logDir;

  /// Copies of photos added to the TV review by hand (ui/tv_review_screen.dart).
  Directory get reviewPhotoDir => Directory(p.join(logDir.parent.path, 'review_photos'));

  final _changes = <void Function()>[];
  void addListener(void Function() f) => _changes.add(f);
  void removeListener(void Function() f) => _changes.remove(f);
  void _notify() {
    _games.clear();
    for (final f in List.of(_changes)) {
      f();
    }
  }

  Future<bool> hasFile(String name, int crc) async =>
      (await db.query('files', where: 'name = ? AND crc = ?', whereArgs: [name, crc], limit: 1))
          .isNotEmpty;

  /// Stores a file received from the logger and rebuilds the affected trips.
  /// Importing the same file twice is harmless.
  ///
  /// [shift] moves every timestamp; the built-in sample trips use it so they
  /// can never collide with real logs.
  Future<ImportResult> importLog(String name, Uint8List bytes, int crc, {Duration shift = Duration.zero}) async {
    if (await hasFile(name, crc)) {
      return const ImportResult(
          alreadyHad: true, newPoints: 0, newCatches: 0, undatedCatches: 0, badLines: 0, tripIds: {});
    }
    // Parse first: a file we can't read is never stored or confirmed.
    var parsed = parseLogCsv(latin1.decode(bytes));
    if (shift != Duration.zero) parsed = _shifted(parsed, shift);

    await logDir.create(recursive: true);
    final base = p.basenameWithoutExtension(name);
    final file = File(p.join(logDir.path, '$base-${crc.toRadixString(16).padLeft(8, '0')}.csv'));
    await file.writeAsBytes(bytes, flush: true);

    var newPoints = 0, newCatches = 0;
    await db.transaction((txn) async {
      final fileId = await txn.insert('files', {
        'name': name,
        'crc': crc,
        'size': bytes.length,
        'received_at': DateTime.now().millisecondsSinceEpoch,
        'path': file.path,
        'points': parsed.points.length,
        'catches': parsed.catches.length,
      });
      final before = Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM points')) ?? 0;
      final beforeC = Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM catches')) ?? 0;
      final batch = txn.batch();
      for (final pt in parsed.points) {
        batch.insert(
            'points',
            {
              't': pt.t,
              'lat': pt.lat,
              'lon': pt.lon,
              'alt': pt.altM,
              'speed': pt.speedKmh,
              'course': pt.courseDeg,
              'hdop': pt.hdop,
              'sats': pt.sats,
              'file_id': fileId,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final c in parsed.catches) {
        batch.insert(
            'catches',
            {
              't': c.t,
              'angler': c.angler,
              'lat': c.lat,
              'lon': c.lon,
              'alt': c.altM,
              'fix_age': c.fixAgeS,
              'file_id': fileId,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await batch.commit(noResult: true);
      newPoints = (Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM points')) ?? 0) - before;
      newCatches = (Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM catches')) ?? 0) - beforeC;
    });

    final times = [
      ...parsed.points.map((e) => e.t),
      ...parsed.catches.map((e) => e.t).whereType<int>(),
    ];
    final tripIds = await rebuildTrips();
    final touched = <int>{};
    if (times.isNotEmpty) {
      final trips = await this.trips();
      for (final t in times) {
        for (final trip in trips) {
          if (t >= trip.stats.startMs && t <= trip.stats.endMs) {
            touched.add(trip.id);
            break;
          }
        }
      }
    }
    assert(tripIds.containsAll(touched));
    _notify();
    return ImportResult(
      alreadyHad: false,
      newPoints: newPoints,
      newCatches: newCatches,
      undatedCatches: parsed.undatedCatches,
      badLines: parsed.badLines,
      tripIds: touched,
    );
  }

  static ParsedLog _shifted(ParsedLog l, Duration d) => ParsedLog(
        points: [
          for (final p in l.points)
            TrackPoint(
                time: p.time.add(d),
                lat: p.lat,
                lon: p.lon,
                altM: p.altM,
                speedKmh: p.speedKmh,
                courseDeg: p.courseDeg,
                hdop: p.hdop,
                sats: p.sats)
        ],
        catches: [
          for (final c in l.catches)
            CatchEvent(
                angler: c.angler,
                time: c.time?.add(d),
                lat: c.lat,
                lon: c.lon,
                altM: c.altM,
                fixAgeS: c.fixAgeS)
        ],
        badLines: l.badLines,
      );

  static const samplePrefix = 'sample-';

  Future<bool> hasSamples() async => (await db.query('files',
          where: 'name LIKE ?', whereArgs: ['$samplePrefix%'], limit: 1))
      .isNotEmpty;

  /// Deletes the sample trips and nothing else: their points, catches,
  /// files and cached conditions. Real trips, the trip meter's reset and
  /// settings are kept.
  Future<void> removeSamples() async =>
      _removeFiles(await db.query('files', where: 'name LIKE ?', whereArgs: ['$samplePrefix%']));

  Future<void> _removeFiles(List<Map<String, Object?>> files) async {
    await db.transaction((txn) async {
      for (final f in files) {
        await txn.delete('points', where: 'file_id = ?', whereArgs: [f['id']]);
        await txn.delete('catches', where: 'file_id = ?', whereArgs: [f['id']]);
        await txn.delete('files', where: 'id = ?', whereArgs: [f['id']]);
      }
    });
    for (final f in files) {
      final path = f['path'] as String?;
      if (path != null) {
        try {
          await File(path).delete();
        } catch (_) {}
      }
    }
    await rebuildTrips();
    // Conditions cached for trips that no longer exist.
    await db.delete('trip_conditions', where: 'trip_id NOT IN (SELECT id FROM trips)');
    _previewCache.clear();
    _notify();
  }

  // --- Old trips from GPX files and Google My Maps (core/my_maps.dart) ------
  //
  // Each is a file named 'mymaps-<map id>~<title>.csv', or
  // 'mymaps-gpx-<checksum>~<title>.csv' from GPX files. They count in the
  // all-time totals, and in the trip meter until it's reset (they're from before
  // any reset). They can be removed one by one.

  static const oldTripPrefix = 'mymaps-';

  Future<List<OldTripFile>> oldTrips() async {
    final out = <OldTripFile>[];
    for (final f in await db.query('files',
        where: 'name LIKE ?', whereArgs: ['$oldTripPrefix%'], orderBy: 'id')) {
      final name = f['name'] as String;
      final id = f['id'] as int;
      Future<Map<String, Object?>?> edge(String dir) async => (await db.query('points',
              columns: ['t', 'lat', 'lon'], where: 'file_id = ?', whereArgs: [id], orderBy: 't $dir', limit: 1))
          .firstOrNull;
      final first = await edge('ASC'), last = await edge('DESC');
      out.add(OldTripFile(
        id,
        mid: name.substring(oldTripPrefix.length, name.indexOf('~')),
        title: name.substring(name.indexOf('~') + 1, name.length - '.csv'.length),
        start: first == null ? null : _at(first),
        end: last == null ? null : _at(last),
        from: first == null ? null : (first['lat'] as double, first['lon'] as double),
      ));
    }
    return out;
  }

  /// The old trip already here that [trip] is another copy of (the same map
  /// or file, or one that starts at exactly the same spot), or null.
  Future<OldTripFile?> sameOldTrip(OldTrip trip) async {
    final (lat, lon) = trip.tracks.first.points.first;
    for (final t in await oldTrips()) {
      if (t.mid == trip.mid) return t;
      // About a centimetre: the two copies are rounded differently.
      if (t.from case (final a, final b) when (a - lat).abs() < 1e-7 && (b - lon).abs() < 1e-7) return t;
    }
    return null;
  }

  /// Adds [trip], its times moved by [shift], in place of the copy already
  /// here if there is one ([sameOldTrip]). Refuses one that would land on top
  /// of anything else, so a real trip can never be changed by it.
  Future<ImportResult> addOldTrip(OldTrip trip, {Duration shift = Duration.zero}) async {
    final copy = await sameOldTrip(trip);
    final gap = tripGap.inMilliseconds;
    final from = trip.start.add(shift).millisecondsSinceEpoch - gap;
    final to = trip.end.add(shift).millisecondsSinceEpoch + gap;
    final a = copy?.start?.millisecondsSinceEpoch, b = copy?.end?.millisecondsSinceEpoch;
    for (final t in await trips()) {
      if (t.old && a != null && b != null && t.stats.startMs >= a && t.stats.endMs <= b) continue;
      if (t.stats.startMs <= to && t.stats.endMs >= from) {
        throw const MyMapsException('There is already a trip at that date and time.');
      }
    }
    final bytes = trip.toCsv(shift: shift);
    final title = trip.title.replaceAll(RegExp(r'[/\\~:*?"<>|]'), ' ').trim();
    if (copy != null) await removeOldTrip(copy.fileId);
    return importLog('$oldTripPrefix${trip.mid}~$title.csv', bytes, Crc32.of(bytes));
  }

  /// Removes one old trip and nothing else. The map itself isn't touched.
  Future<void> removeOldTrip(int fileId) async => _removeFiles(await db.query('files',
      where: 'id = ? AND name LIKE ?', whereArgs: [fileId, '$oldTripPrefix%']));

  /// The trips that were brought in, and from where. A trip's id is its first point's time.
  Future<Map<int, OldSource>> _oldTripIds() async => {
        for (final r in await db.rawQuery(
            'SELECT points.t AS t, files.name AS name FROM points JOIN files ON files.id = points.file_id '
            'WHERE points.t IN (SELECT id FROM trips) AND files.name LIKE ?',
            ['$oldTripPrefix%']))
          r['t'] as int: (r['name'] as String).startsWith('$oldTripPrefix${OldTrip.gpxPrefix}')
              ? OldSource.gpx
              : OldSource.myMaps,
      };

  /// Settings that are data rather than preferences: "Erase all data"
  /// removes these and keeps every other setting.
  static const _dataSettings = [_meterResetKey, 'meter_reset_pending_ms', _freshPendingKey];

  /// Deletes everything synced or added to this phone: trips (real and
  /// sample), points, catches, events, power readings, received data and its
  /// copies on disk, and cached conditions. This phone also gets a new phone
  /// id, so the next sync brings the logger's whole history across again.
  /// The anglers and other settings are kept. Photos stay in the gallery (copies
  /// added to the TV review go); nothing on the logger changes.
  ///
  /// With [keepPhoneId] the logger still knows what this phone has had, so the
  /// next sync brings only what it hasn't.
  Future<void> eraseAll({bool keepPhoneId = false}) async {
    final gone = [..._dataSettings, if (!keepPhoneId) _phoneIdKey];
    await db.transaction((txn) async {
      for (final t in ['trip_conditions', 'trips', 'catches', 'points', 'files', 'events', 'power', 'segments']) {
        await txn.delete(t);
      }
      await txn.delete('settings',
          where: 'key IN (${List.filled(gone.length, '?').join(', ')})', whereArgs: gone);
    });
    try {
      if (await logDir.exists()) await logDir.delete(recursive: true);
      if (await reviewPhotoDir.exists()) await reviewPhotoDir.delete(recursive: true);
    } catch (_) {
      // A file we can't delete is harmless: nothing refers to it any more.
    }
    _previewCache.clear();
    _notify();
  }

  // --- Start fresh (docs/ble-protocol.md, "Start fresh") -------------------
  //
  // Clears the phone now. The next sync brings everything the logger has that
  // this phone hasn't had, keeps what was logged after Start fresh was chosen,
  // and only then has the logger archive its card, so old trips can't sync
  // back and a new one is never archived before it's here.

  /// When Start fresh was chosen (ms), until the logger has archived its logs.
  /// '1' from app versions before 2026-12-28, which didn't keep the time.
  static const _freshPendingKey = 'start_fresh_pending';

  /// Erases this phone (as [eraseAll]), switches Demo off, and queues the
  /// logger's START_FRESH for the next sync.
  Future<void> startFresh({DateTime? now}) async {
    // What the logger last said about home, trips and the clock won't be sent
    // again, and says how to read what comes next.
    final keep = [
      for (final types in ["'home'", "'base'", "'trip_start', 'trip_end'", "'clock'"])
        ...await db.query('events', where: 'type IN ($types) AND t IS NOT NULL', orderBy: 't DESC, id DESC', limit: 1),
    ];
    await eraseAll(keepPhoneId: true);
    for (final r in keep) {
      await db.insert('events', r);
    }
    if (await loggerDemo()) await setLoggerDemo(false);
    // To the second, as the logger's rows are.
    await _setSetting(db, _freshPendingKey, '${(now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000 * 1000}');
    _notify();
  }

  /// The logger still has to archive its logs (Start fresh was chosen since the last sync).
  Future<bool> freshPending() async => await _setting(_freshPendingKey) != null;

  /// While [freshPending]: the logger's rows from before this are the old data
  /// Start fresh cleared, and aren't kept. Null keeps everything.
  Future<DateTime?> freshSince() async {
    final ms = int.tryParse(await _setting(_freshPendingKey) ?? '');
    return ms == null || ms <= 1 ? null : _utcMs(ms);
  }

  /// The logger has archived its logs and begins its files again from empty.
  /// This phone's copies of the old ones are set aside, so the new files can't
  /// run into them; what was read from them stays.
  Future<void> freshDelivered() async {
    await db.delete('segments');
    final dir = Directory(p.join(logDir.path, 'streams'));
    if (await dir.exists()) {
      await dir.rename(p.join(logDir.path, 'streams-until-${DateTime.now().millisecondsSinceEpoch}'));
    }
    await _setSetting(db, _freshPendingKey, null);
    _notify();
  }

  final _previewCache = <String, List<(double, double)>>{};

  /// Up to [maxPoints] evenly spaced route points, for the list thumbnails:
  /// the route as the map draws it, every point as logged.
  Future<List<(double, double)>> routePreview(Trip t, {int maxPoints = 90}) async {
    final key = '${t.id}-${t.stats.endMs}-${t.stats.pointCount}';
    final hit = _previewCache[key];
    if (hit != null) return hit;
    final track = await _pointsBetween(t.stats.startMs, t.stats.endMs);
    final pts = <(double, double)>[];
    for (final p in track) {
      if (pts.isEmpty || pts.last != (p.lat, p.lon)) pts.add((p.lat, p.lon));
    }
    final step = (pts.length / maxPoints).ceil().clamp(1, 1 << 30);
    final out = <(double, double)>[
      for (var i = 0; i < pts.length; i += step) pts[i],
      if (pts.isNotEmpty && (pts.length - 1) % step != 0) pts.last,
    ];
    _previewCache[key] = out;
    return out;
  }

  /// Recomputes the trips table from all points and catches. Trips whose time
  /// span is unchanged are kept as they are. Returns the ids of all trips.
  Future<Set<int>> rebuildTrips() async {
    final rows = await db.rawQuery(
        'SELECT t FROM points UNION ALL SELECT t FROM catches WHERE t IS NOT NULL ORDER BY t');
    // The logger's home geofence events, when it has a home (docs/metrics.md, "Trips").
    final homeRows = <HomeRow>[
      for (final r in await db.query('events',
          columns: ['t', 'type', 'detail'],
          where: "type IN ('home', 'base', 'trip_start', 'trip_end') AND t IS NOT NULL",
          orderBy: 't'))
        (t: r['t'] as int, type: r['type'] as String, detail: r['detail'] as String),
    ];
    final fence = <FenceEvent>[
      for (final r in homeRows)
        if (FenceEvent.kindOf(r.type, r.detail) case final k?) FenceEvent(r.t, k),
    ];
    if (fence.isNotEmpty) {
      // Trips the logger's events leave out, from the points it logged.
      final h = await home();
      final logged = await db.query('points',
          where: 'file_id IS NULL AND t >= ?', whereArgs: [homeRows.first.t], orderBy: 't');
      fence.addAll(missedTrips([for (final r in logged) _pointFromRow(r)], homeRows,
          fallback: h == null ? null : HomeCircle(h.lat, h.lon, h.radiusM.toDouble())));
    }
    final windows = splitTripsWithFence([for (final r in rows) r['t'] as int], fence);
    final existing = {
      for (final r in await db.query('trips', columns: ['id', 'end_t'])) r['id'] as int: r['end_t'] as int
    };
    final keep = <int>{};
    final batch = db.batch();
    for (final w in windows) {
      keep.add(w.startMs);
      if (existing[w.startMs] == w.endMs) {
        // Same span. Re-check the counts cheaply in case a catch was added inside.
        final n = Sqflite.firstIntValue(await db.rawQuery(
                'SELECT COUNT(*) FROM points WHERE t BETWEEN ? AND ?', [w.startMs, w.endMs])) ??
            0;
        // A trip from before schema version 3 has old-rule figures: recompute it.
        final stored = Sqflite.firstIntValue(await db.rawQuery(
                'SELECT points FROM trips WHERE id = ? AND water_s IS NOT NULL', [w.startMs])) ??
            -1;
        final storedCatches = (await db.rawQuery('SELECT catches FROM trips WHERE id = ?', [w.startMs]))
            .first['catches'] as String;
        final c = Sqflite.firstIntValue(await db.rawQuery(
                'SELECT COUNT(*) FROM catches WHERE t BETWEEN ? AND ?', [w.startMs, w.endMs])) ??
            0;
        final storedC = (jsonDecode(storedCatches) as Map).values.fold<int>(0, (a, b) => a + (b as int));
        if (n == stored && c == storedC) continue;
      }
      final pts = await _pointsBetween(w.startMs, w.endMs);
      final cs = await _catchesBetween(w.startMs, w.endMs);
      final s = computeTripStats(pts, [for (final c in cs) c.event]);
      batch.insert('trips', _tripRow(w.startMs, s), conflictAlgorithm: ConflictAlgorithm.replace);
    }
    for (final id in existing.keys) {
      if (!keep.contains(id)) batch.delete('trips', where: 'id = ?', whereArgs: [id]);
    }
    await batch.commit(noResult: true);
    return keep;
  }

  /// Points from the logger that are in no trip, because they were logged at
  /// home, and when the newest was. Null if there are none.
  Future<({int count, DateTime newest})?> pointsAtHome() async {
    final r = (await db.rawQuery('SELECT COUNT(*) AS n, MAX(t) AS t, lat, lon FROM points WHERE file_id IS NULL AND NOT EXISTS '
            '(SELECT 1 FROM trips WHERE points.t BETWEEN trips.id AND trips.end_t)'))
        .single;
    final n = r['n'] as int;
    return n == 0 ? null : (count: n, newest: _at(r));
  }

  static const _tripRulesKey = 'trip_rules';

  /// Raise this when the way trips are split changes: the trips already on the
  /// phone are worked out again at the next start. 2: missedTrips().
  static const _tripRules = '2';

  /// Recomputes the trips once after the rules change, and any stored before
  /// the movement rule (schema version 3). Only the trips table changes, never
  /// what was logged. Cheap when there's nothing to do.
  Future<void> upgradeTrips() async {
    final stale = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM trips WHERE water_s IS NULL')) ??
        0;
    if (stale == 0 && await _setting(_tripRulesKey) == _tripRules) return;
    await rebuildTrips();
    await _setSetting(db, _tripRulesKey, _tripRules);
    _notify();
  }

  Map<String, Object?> _tripRow(int id, TripStats s) => {
        'id': id,
        'end_t': s.endMs,
        'distance_m': s.distanceM,
        'moving_s': 0,
        'water_s': s.waterS,
        'max_speed': s.maxSpeedKmh,
        'points': s.pointCount,
        'catches': jsonEncode(s.catchesByAngler),
        'min_lat': s.bounds?.minLat,
        'min_lon': s.bounds?.minLon,
        'max_lat': s.bounds?.maxLat,
        'max_lon': s.bounds?.maxLon,
      };

  Trip _tripFromRow(Map<String, Object?> r, Map<int, OldSource> old) {
    final b = r['min_lat'] == null
        ? null
        : GeoBounds(r['min_lat'] as double, r['min_lon'] as double, r['max_lat'] as double,
            r['max_lon'] as double);
    return Trip(
      r['id'] as int,
      TripStats(
        startMs: r['id'] as int,
        endMs: r['end_t'] as int,
        distanceM: (r['distance_m'] as num).toDouble(),
        waterS: (r['water_s'] as int?) ?? 0,
        maxSpeedKmh: (r['max_speed'] as num?)?.toDouble(),
        pointCount: r['points'] as int,
        catchesByAngler: (jsonDecode(r['catches'] as String) as Map).cast<String, int>(),
        bounds: b,
      ),
      source: old[r['id']],
    );
  }

  /// All trips, newest first.
  Future<List<Trip>> trips() async {
    final old = await _oldTripIds();
    return [for (final r in await db.query('trips', orderBy: 'id DESC')) _tripFromRow(r, old)];
  }

  Future<Trip?> trip(int id) async {
    final r = await db.query('trips', where: 'id = ?', whereArgs: [id]);
    return r.isEmpty ? null : _tripFromRow(r.first, await _oldTripIds());
  }

  Future<TripData?> tripData(int id) async {
    final t = await trip(id);
    if (t == null) return null;
    return TripData(t, await _pointsBetween(t.stats.startMs, t.stats.endMs),
        await _catchesBetween(t.stats.startMs, t.stats.endMs));
  }

  // --- The fishing game (data/trip_game.dart) --------------------------------

  final _games = <String, TripGame>{};

  /// Trip [t] as the game, for [names] (in button order). Cached until the data changes.
  Future<TripGame> tripGame(Trip t, List<String> names, {required bool fromHome}) async {
    final key = '${t.id}|${names.join(',')}|$fromHome';
    final hit = _games[key];
    if (hit != null) return hit;
    final g = scoreCatches(await _catchesBetween(t.stats.startMs, t.stats.endMs), names,
        track: await _pointsBetween(t.stats.startMs, t.stats.endMs));
    return _games[key] = g;
  }

  /// The game since the trip meter's reset (every trip if it's never been reset),
  /// scored trip by trip and added up. A trip under way at the reset counts only
  /// from the reset on, as the meter does.
  Future<TripGame> meterGame(List<String> names, {required bool fromHome}) async {
    final since = (await meterResetAt())?.millisecondsSinceEpoch;
    var total = TripGame.empty(names);
    for (final t in await trips()) {
      if (since != null && t.stats.endMs < since) continue;
      if (since == null || t.stats.startMs >= since) {
        total = total.plus(await tripGame(t, names, fromHome: fromHome));
      } else {
        total = total.plus(scoreCatches(await _catchesBetween(since, t.stats.endMs), names,
            track: await _pointsBetween(since, t.stats.endMs)));
      }
    }
    return total;
  }

  /// Every catch with a place, from every trip, old ones brought in too, for the
  /// all-time heat map. Not the demo's, which are made up.
  Future<List<StoredCatch>> placedCatches() async => [
        for (final r in await db.query('catches',
            where: 'lat IS NOT NULL AND lon IS NOT NULL AND NOT (lat = 0 AND lon = 0) '
                'AND (file_id IS NULL OR file_id NOT IN (SELECT id FROM files WHERE name LIKE ?))',
            whereArgs: ['$samplePrefix%'],
            orderBy: 't'))
          _catchFromRow(r)
      ];

  /// Catches the logger made before it knew the date. They can't be placed in a trip.
  Future<List<StoredCatch>> undatedCatches() async =>
      [for (final r in await db.query('catches', where: 't IS NULL', orderBy: 'id')) _catchFromRow(r)];

  Future<int> fileCount() async =>
      Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM files')) ?? 0;

  /// When data last arrived from the logger (sample and old trips don't count).
  Future<DateTime?> lastSync() async {
    final v = Sqflite.firstIntValue(await db.rawQuery(
        'SELECT MAX(t) FROM (SELECT MAX(received_at) AS t FROM files WHERE name NOT LIKE ? AND name NOT LIKE ? '
        'UNION ALL SELECT MAX(updated_at) FROM segments)',
        ['$samplePrefix%', '$oldTripPrefix%']));
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v);
  }

  // ---- Settings ----

  Future<String?> _setting(String key) async {
    final r = await db.query('settings', where: 'key = ?', whereArgs: [key], limit: 1);
    return r.isEmpty ? null : r.first['value'] as String;
  }

  Future<void> _setSetting(DatabaseExecutor ex, String key, String? value) async {
    if (value == null) {
      await ex.delete('settings', where: 'key = ?', whereArgs: [key]);
    } else {
      await ex.insert('settings', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  // The big fish they've judged (core/fish_judging.dart). Kept through an erase,
  // because it's their own answers and nothing could bring it back; it goes by
  // time, so it fits its trips again if those return.
  static const _judgingKey = 'judged_fish';

  Future<Judging> judging() async {
    final raw = await _setting(_judgingKey);
    return raw == null ? const Judging() : Judging.fromJson(jsonDecode(raw) as Map<String, Object?>);
  }

  Future<void> setJudging(Judging j) async {
    await _setSetting(db, _judgingKey, jsonEncode(j.toJson()));
    _notify();
  }

  /// Whether the logger this phone last met records while a phone is connected
  /// (LoggerLink.records), or null if it hasn't met one.
  Future<bool?> loggerRecords() async => switch (await _setting(_loggerRecordsKey)) { null => null, final v => v == '1' };
  Future<void> setLoggerRecords(bool v) => _setSetting(db, _loggerRecordsKey, v ? '1' : '0');
  static const _loggerRecordsKey = 'logger_records';

  // --- Home geofence (docs/metrics.md, "Trips") ----------------------------
  //
  // The phone owns the home; the logger gets it at the next sync and works out
  // trips with it. 'home' is what's set, 'home_pending' the same until the
  // logger has it.

  static const _homeKey = 'home';
  static const _homePendingKey = 'home_pending';

  /// The home set on this phone, or null if none.
  Future<HomeSetting?> home() async {
    final raw = await _setting(_homeKey);
    if (raw == null) return null;
    final h = HomeSetting.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    return h.set ? h : null;
  }

  /// Sets the home, or clears it with null. The logger gets it at the next sync.
  Future<void> setHome(HomeSetting? h) async {
    final v = jsonEncode((h ?? const HomeSetting.cleared()).toJson());
    await db.transaction((txn) async {
      await _setSetting(txn, _homeKey, v);
      await _setSetting(txn, _homePendingKey, v);
    });
    _notify();
  }

  /// Where the logger last logged a point, as (lat, lon), or null if never.
  Future<(double, double)?> lastPosition() async {
    final r = await db.query('points', columns: ['lat', 'lon'], orderBy: 't DESC', limit: 1);
    return r.isEmpty ? null : (r.first['lat'] as double, r.first['lon'] as double);
  }

  /// A home change the logger doesn't have yet.
  Future<HomeSetting?> homePending() async {
    final raw = await _setting(_homePendingKey);
    return raw == null ? null : HomeSetting.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  /// The logger took [h]. A newer change made meanwhile stays pending.
  Future<void> homeDelivered(HomeSetting h) async {
    final raw = await _setting(_homePendingKey);
    if (raw == jsonEncode(h.toJson())) await _setSetting(db, _homePendingKey, null);
  }

  // --- Demo mode on the logger (docs/ble-protocol.md, "Demo mode") --------
  //
  // The phone owns it, like the home: 'logger_demo' is what's set here,
  // 'logger_demo_pending' the same until the logger has it.

  static const _demoKey = 'logger_demo';
  static const _demoPendingKey = 'logger_demo_pending';

  /// Whether demo mode is switched on for the logger (it may still be waiting for a sync).
  Future<bool> loggerDemo() async => await _setting(_demoKey) == '1';

  /// Switches the logger's demo mode. The logger gets it at the next sync.
  Future<void> setLoggerDemo(bool on) async {
    await db.transaction((txn) async {
      await _setSetting(txn, _demoKey, on ? '1' : '0');
      await _setSetting(txn, _demoPendingKey, on ? '1' : '0');
    });
    _notify();
  }

  /// A demo mode change the logger doesn't have yet, or null.
  Future<bool?> loggerDemoPending() async {
    final raw = await _setting(_demoPendingKey);
    return raw == null ? null : raw == '1';
  }

  /// The logger took [on]. A newer change made meanwhile stays pending.
  Future<void> loggerDemoDelivered(bool on) async {
    if (await _setting(_demoPendingKey) == (on ? '1' : '0')) await _setSetting(db, _demoPendingKey, null);
    _notify();
  }

  // --- The GPS module's features (docs/gps-module.md) ---------------------
  //
  // Set here on the Dev screen, sent at the next sync. 'gps_report' is what
  // the chip said at the last sync, kept for the screen.

  static const _gpsKey = 'gps_features';
  static const _gpsPendingKey = 'gps_features_pending';
  static const _gpsReportKey = 'gps_report';

  Future<GpsFeatures> gpsFeatures() async => GpsFeatures.fromFlags(int.parse(await _setting(_gpsKey) ?? '0'));

  /// Switches the GPS module's features. The logger gets them at the next sync.
  Future<void> setGpsFeatures(GpsFeatures f) async {
    await db.transaction((txn) async {
      await _setSetting(txn, _gpsKey, '${f.flags}');
      await _setSetting(txn, _gpsPendingKey, '${f.flags}');
    });
    _notify();
  }

  /// A change to the GPS features the logger doesn't have yet, or null.
  Future<GpsFeatures?> gpsFeaturesPending() async {
    final raw = await _setting(_gpsPendingKey);
    return raw == null ? null : GpsFeatures.fromFlags(int.parse(raw));
  }

  /// The logger reported [e]. If this phone sent a change, [delivered] is what
  /// it sent; a newer change made meanwhile stays pending. With nothing
  /// pending, the switches follow the logger (another phone may have set them).
  Future<void> gpsFromLogger(GpsEvent e, {GpsFeatures? delivered}) async {
    await db.transaction((txn) async {
      final rows = await txn.query('settings', where: 'key = ?', whereArgs: [_gpsPendingKey], limit: 1);
      final pending = rows.isEmpty ? null : rows.first['value'] as String;
      if (pending == null || pending == '${delivered?.flags}') {
        await _setSetting(txn, _gpsPendingKey, null);
        await _setSetting(txn, _gpsKey, '${e.features.flags}');
      }
      await _setSetting(
          txn,
          _gpsReportKey,
          jsonEncode({
            'at': DateTime.now().millisecondsSinceEpoch,
            'flags': e.features.flags,
            'sea': e.sea.index,
            'southpan': e.southPan.index,
            'power': e.powerSave.index,
            'quality': e.quality,
            'sats': e.sats,
            'chip': e.chip,
          }));
    });
    _notify();
  }

  /// What the GPS chip said at the last sync, and when (local time), or null.
  Future<(DateTime, GpsEvent)?> gpsReport() async {
    final raw = await _setting(_gpsReportKey);
    if (raw == null) return null;
    final j = jsonDecode(raw) as Map<String, dynamic>;
    return (
      DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
      GpsEvent(
        features: GpsFeatures.fromFlags(j['flags'] as int),
        sea: GpsSettingState.fromCode(j['sea'] as int),
        southPan: GpsSettingState.fromCode(j['southpan'] as int),
        powerSave: GpsSettingState.fromCode(j['power'] as int),
        quality: j['quality'] as int,
        sats: j['sats'] as int,
        chip: j['chip'] as String,
      ),
    );
  }

  // --- The logger's screen ------------------------------------------------

  static const _screenKey = 'screen_levels';
  static const _screenPendingKey = 'screen_levels_pending';

  Future<ScreenLevels> screenLevels() async {
    final raw = await _setting(_screenKey);
    return raw == null ? const ScreenLevels() : ScreenLevels.parse(raw);
  }

  /// Sets how bright the logger's screen is. The logger gets it at the next sync.
  Future<void> setScreenLevels(ScreenLevels s) async {
    await db.transaction((txn) async {
      await _setSetting(txn, _screenKey, '$s');
      await _setSetting(txn, _screenPendingKey, '$s');
    });
    _notify();
  }

  /// Levels the logger doesn't have yet, or null.
  Future<ScreenLevels?> screenLevelsPending() async {
    final raw = await _setting(_screenPendingKey);
    return raw == null ? null : ScreenLevels.parse(raw);
  }

  /// The logger's levels are [s]. As with [gpsFromLogger], a change newer than
  /// [delivered] stays pending, and with nothing pending the phone follows.
  Future<void> screenFromLogger(ScreenLevels s, {ScreenLevels? delivered}) async {
    await db.transaction((txn) async {
      final rows = await txn.query('settings', where: 'key = ?', whereArgs: [_screenPendingKey], limit: 1);
      final pending = rows.isEmpty ? null : rows.first['value'] as String;
      if (pending != null && pending != delivered?.toString()) return;
      await _setSetting(txn, _screenPendingKey, null);
      await _setSetting(txn, _screenKey, '$s');
    });
    _notify();
  }

  // --- Batteries ----------------------------------------------------------

  /// The sets of batteries the logger has run on, oldest first, from the
  /// synced power readings.
  Future<List<BatterySet>> batteries() async {
    final clocks = <int, BootClock>{};
    for (final r in await db.query('events',
        columns: ['boot', 't', 'uptime_ms'],
        where: "type = 'clock' AND boot IS NOT NULL AND t IS NOT NULL AND uptime_ms IS NOT NULL",
        orderBy: 'id')) {
      clocks.putIfAbsent(
          r['boot'] as int, () => (time: _utcMs(r['t'] as int), uptimeMs: r['uptime_ms'] as int));
    }
    final sets = batterySets([
      for (final r in await db.query('power', orderBy: 'boot, uptime_ms'))
        (
          boot: r['boot'] as int,
          uptimeMs: r['uptime_ms'] as int,
          time: r['t'] == null
              ? dateFromClock(clocks[r['boot'] as int], r['uptime_ms'] as int)
              : _utcMs(r['t'] as int),
          millivolts: r['mv'] as int,
          source: r['source'] as String,
          backlightPct: r['backlight'] as int?,
          transfer: r['mode'] == 'transfer',
        ),
    ], updates: [
      for (final r in await db.query('events',
          columns: ['boot', 'uptime_ms'],
          where: "type = 'fw_update' AND boot IS NOT NULL AND uptime_ms IS NOT NULL",
          orderBy: 'boot, uptime_ms'))
        (boot: r['boot'] as int, uptimeMs: r['uptime_ms'] as int),
    ]);
    for (final s in sets) {
      if (s.first case final t?) s.first = await localTime(t.millisecondsSinceEpoch);
      if (s.last case final t?) s.last = await localTime(t.millisecondsSinceEpoch);
    }
    return sets;
  }

  /// The time of a points row, on the clock where it was logged.
  static DateTime _at(Map<String, Object?> point) =>
      placeTime(point['t'] as int, point['lat'] as double, point['lon'] as double);

  /// [ms] on the clock where the logger was then: at its last point before, or
  /// its first one after. Without any it's the phone's clock.
  Future<DateTime> localTime(int ms) async {
    Future<Map<String, Object?>?> point(String where, String order) async => (await db.query('points',
            columns: ['lat', 'lon'], where: where, whereArgs: [ms], orderBy: 't $order', limit: 1))
        .firstOrNull;
    final p = await point('t <= ?', 'DESC') ?? await point('t > ?', 'ASC');
    return placeTime(ms, p?['lat'] as double?, p?['lon'] as double?);
  }

  static DateTime _utcMs(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

  // --- App updates (lib/update/app_update.dart) ---------------------------

  static const _updateBetaKey = 'update_beta';
  static const _updateCheckedKey = 'update_checked_ms';

  /// Whether app updates include beta (pull request) builds.
  Future<bool> updateBeta() async => await _setting(_updateBetaKey) == '1';

  Future<void> setUpdateBeta(bool beta) => _setSetting(db, _updateBetaKey, beta ? '1' : null);

  /// When GitHub was last asked for app updates.
  Future<DateTime?> updateCheckedAt() async => _utc(await _setting(_updateCheckedKey));

  Future<void> setUpdateCheckedAt(DateTime at) => _setSetting(db, _updateCheckedKey, '${at.millisecondsSinceEpoch}');

  // --- Trip meter ---------------------------------------------------------
  //
  // Like a car's trip meter: catches, distance and time on the water since
  // the last reset. It lives on this phone only and is worked out from the
  // synced data. (The logger's screen has its own trip, from power-on.)

  static const _meterResetKey = 'meter_reset_ms';

  DateTime? _utc(String? ms) =>
      ms == null ? null : DateTime.fromMillisecondsSinceEpoch(int.parse(ms), isUtc: true);

  /// When the meter was last reset, or null if it never has been (it then
  /// counts everything).
  Future<DateTime?> meterResetAt() async => _utc(await _setting(_meterResetKey));

  /// Resets the meter to zero now (or at [at]).
  Future<DateTime> resetMeter({DateTime? at}) async {
    // Whole seconds: the logger's times have no milliseconds.
    final ms = ((at ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000) * 1000;
    await _setSetting(db, _meterResetKey, '$ms');
    _notify();
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  /// The trip meter: everything since the last reset. A trip under way at the
  /// reset counts only from the reset on.
  Future<MeterReading> meter() async {
    final since = (await meterResetAt())?.millisecondsSinceEpoch;
    final all = await trips();
    if (since == null) return sumTrips(all.map((t) => t.stats));
    final parts = <TripStats>[];
    for (final t in all) {
      if (t.stats.endMs < since) continue;
      if (t.stats.startMs >= since) {
        parts.add(t.stats);
      } else {
        final pts = await _pointsBetween(since, t.stats.endMs);
        final cs = await _catchesBetween(since, t.stats.endMs);
        parts.add(computeTripStats(pts, [for (final c in cs) c.event]));
      }
    }
    return sumTrips(parts);
  }

  /// All-time totals, including catches made before the logger had the time.
  Future<MeterReading> totals() async {
    final byAngler = {
      for (final r in await db.rawQuery('SELECT angler, COUNT(*) AS n FROM catches GROUP BY angler'))
        r['angler'] as String: r['n'] as int
    };
    return sumTrips((await trips()).map((t) => t.stats), catchesByAngler: byAngler);
  }

  Future<List<TrackPoint>> _pointsBetween(int a, int b) async => [
        for (final r in await db.query('points', where: 't BETWEEN ? AND ?', whereArgs: [a, b], orderBy: 't'))
          _pointFromRow(r)
      ];

  static TrackPoint _pointFromRow(Map<String, Object?> r) => TrackPoint(
      time: DateTime.fromMillisecondsSinceEpoch(r['t'] as int, isUtc: true),
      lat: r['lat'] as double,
      lon: r['lon'] as double,
      altM: (r['alt'] as num?)?.toDouble(),
      speedKmh: (r['speed'] as num?)?.toDouble(),
      courseDeg: (r['course'] as num?)?.toDouble(),
      hdop: (r['hdop'] as num?)?.toDouble(),
      sats: r['sats'] as int?,
    );

  Future<List<StoredCatch>> _catchesBetween(int a, int b) async => [
        for (final r in await db.query('catches', where: 't BETWEEN ? AND ?', whereArgs: [a, b], orderBy: 't'))
          _catchFromRow(r)
      ];

  StoredCatch _catchFromRow(Map<String, Object?> r) => StoredCatch(
        r['id'] as int,
        CatchEvent(
          angler: r['angler'] as String,
          time: r['t'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['t'] as int, isUtc: true),
          lat: (r['lat'] as num?)?.toDouble(),
          lon: (r['lon'] as num?)?.toDouble(),
          altM: (r['alt'] as num?)?.toDouble(),
          fixAgeS: r['fix_age'] as int?,
        ),
      );

  // ---- Conditions cache ----

  Future<Map<String, Object?>?> cachedConditions(int tripId) async {
    final r = await db.query('trip_conditions', where: 'trip_id = ?', whereArgs: [tripId]);
    return r.isEmpty ? null : r.first;
  }

  Future<void> saveConditions(int tripId, double lat, double lon, String? weather, String? marine) async {
    await db.insert(
        'trip_conditions',
        {
          'trip_id': tripId,
          'fetched_at': DateTime.now().millisecondsSinceEpoch,
          'lat': lat,
          'lon': lon,
          'weather': weather,
          'marine': marine,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ---- Logger data streams (protocol v5) ----------------------------------

  static const _phoneIdKey = 'phone_id';
  static const _buttonsKey = 'anglers_buttons';
  static const _buttonsPendingKey = 'anglers_pending';

  /// This phone's id for the logger's upload log: 16 random bytes, made once.
  /// "Erase all data" makes a new one, so the logger sends everything again.
  Future<Uint8List> phoneId() async {
    final hex = await _setting(_phoneIdKey);
    if (hex != null && hex.length == 32) {
      return Uint8List.fromList([for (var i = 0; i < 32; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)]);
    }
    final rnd = Random.secure();
    final id = Uint8List.fromList(List.generate(16, (_) => rnd.nextInt(256)));
    await _setSetting(db, _phoneIdKey, id.map((b) => b.toRadixString(16).padLeft(2, '0')).join());
    return id;
  }

  File _segmentFile(LogStream stream, int day, String? archive) => File(p.join(logDir.path,
      archive == null ? 'streams' : 'archive-$archive', stream.name, day == 0 ? 'undated.csv' : '$day.csv'));

  /// Stores a piece of a segment from the logger and reads its rows. Once
  /// this returns, the piece is saved and may be acknowledged. Storing the
  /// same piece twice is harmless.
  ///
  /// Points, catches and battery readings from before [since], or from [until]
  /// on, are left out.
  /// [archive] is the logger's archive folder the piece is from, if any.
  Future<PieceResult> importPiece(ReceivedPiece piece, {DateTime? since, DateTime? until, String? archive}) async {
    bool out(DateTime? t) => _outside(t, since, until);
    final file = _segmentFile(piece.stream, piece.day, archive);
    await file.parent.create(recursive: true);
    // An archive's days would clash with the logger's current ones here, so
    // for those each piece is read from the start of its first row.
    final seg = archive != null
        ? const <Map<String, Object?>>[]
        : await db.query('segments',
            where: 'stream = ? AND day = ?', whereArgs: [piece.stream.code, piece.day], limit: 1);
    var parsed = seg.isEmpty ? 0 : seg.first['parsed'] as int;
    final fileLen = await file.exists() ? await file.length() : 0;

    // Write the bytes where they belong in the day's file.
    final raf = await file.open(mode: FileMode.append);
    try {
      if (piece.offset > fileLen) {
        // A gap (this phone's copy was lost): what's before it can't be read.
        await raf.setPosition(fileLen);
        await raf.writeFrom(Uint8List(piece.offset - fileLen)..fillRange(0, piece.offset - fileLen, 0x0A));
      }
      await raf.setPosition(piece.offset);
      await raf.writeFrom(piece.bytes);
      if (piece.offset == 0 && fileLen > piece.end) await raf.truncate(piece.end);
      await raf.flush();
    } finally {
      await raf.close();
    }
    // Sent again from earlier (a FETCH): read it again from there.
    if (piece.offset < parsed) parsed = piece.offset;

    // Read whole rows from where reading stopped; a row cut at the piece's
    // end waits for the next piece. Rows only ever start after a newline.
    final all = await file.readAsBytes();
    if (archive != null && piece.offset > 0) parsed = all.lastIndexOf(0x0A, piece.offset - 1) + 1;
    final lastNl = all.lastIndexOf(0x0A);
    final upTo = lastNl < 0 ? 0 : lastNl + 1;
    var from = parsed;
    if (from > 0 && from < all.length && all[from - 1] != 0x0A) {
      final nl = all.indexOf(0x0A, from);
      from = nl < 0 ? upTo : nl + 1;
    }
    final text = from < upTo ? latin1.decode(all.sublist(from, upTo)) : '';
    // The header, for a piece that starts mid-file.
    final firstNl = all.indexOf(0x0A);
    final header = firstNl > 0 ? latin1.decode(all.sublist(0, firstNl)) : '';
    final lines = [if (from > 0 && Columns.isHeader(header)) header, ...text.split('\n')];

    final result = PieceResult(piece.stream, piece.day, piece.bytes.length);
    // Battery and event rows may have no position: the first and last are placed after.
    final ends = <int>[];
    void span(Iterable<DateTime?> times) {
      final ms = [for (final t in times) ?t?.millisecondsSinceEpoch];
      if (ms.isNotEmpty) ends.addAll([ms.reduce(min), ms.reduce(max)]);
    }

    await db.transaction((txn) async {
      switch (piece.stream) {
        case LogStream.track:
          final rows = readTrackRows(lines);
          result.badRows = rows.bad;
          final before = Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM points')) ?? 0;
          final batch = txn.batch();
          final keep = [
            for (final pt in rows.rows)
              if (!out(pt.time)) pt
          ];
          for (final pt in keep) {
            batch.insert('points', _pointRow(pt, null), conflictAlgorithm: ConflictAlgorithm.ignore);
          }
          await batch.commit(noResult: true);
          result.newPoints = (Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM points')) ?? 0) - before;
          result.times.addAll(keep.map((e) => e.t));
          result.days.addAll(keep.map((e) => dayOf(placeTime(e.t, e.lat, e.lon))));
        case LogStream.events:
          final rows = readEventRows(lines);
          result.badRows = rows.bad;
          final batch = txn.batch();
          for (final e in rows.rows) {
            // Older events that say where home was, and so on, still count.
            if (_catchTypes.contains(e.type)) {
              if (out(e.time)) continue;
              if (e.time == null) result.undated.add(e.key);
            }
            batch.insert(
                'events',
                {
                  'key': e.key,
                  't': e.time?.millisecondsSinceEpoch,
                  'boot': e.boot,
                  'uptime_ms': e.uptimeMs,
                  'type': e.type,
                  'button': e.button,
                  'person_id': e.personId,
                  'name': e.name,
                  'lat': e.lat,
                  'lon': e.lon,
                  'fix_age': e.fixAgeS,
                  'detail': e.detail,
                },
                conflictAlgorithm: ConflictAlgorithm.ignore);
          }
          await batch.commit(noResult: true);
          result.events = rows.rows.length;
          span(rows.rows.map((e) => e.time));
        case LogStream.power:
          final rows = readPowerRows(lines);
          result.badRows = rows.bad;
          final batch = txn.batch();
          for (final r in rows.rows) {
            if (out(r.time)) continue;
            batch.insert(
                'power',
                {
                  'boot': r.boot,
                  'uptime_ms': r.uptimeMs,
                  't': r.time?.millisecondsSinceEpoch,
                  'mv': r.millivolts,
                  'source': r.source,
                  'mode': r.mode,
                  'backlight': r.backlightPct,
                },
                conflictAlgorithm: ConflictAlgorithm.ignore);
          }
          await batch.commit(noResult: true);
          result.power = rows.rows.length;
          span(rows.rows.map((r) => r.time));
      }
      if (archive != null) return;
      await txn.insert(
          'segments',
          {
            'stream': piece.stream.code,
            'day': piece.day,
            'size': all.length,
            'parsed': upTo,
            'updated_at': DateTime.now().millisecondsSinceEpoch,
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
    });
    for (final ms in ends) {
      result.days.add(dayOf(await localTime(ms)));
    }
    return result;
  }

  /// After a sync's pieces are stored: works out the catches from the events
  /// and the people from the `anglers` events, then rebuilds the trips.
  /// Returns the new catches and the trips touched.
  ///
  /// [since] and [until] are as for [importPiece], for rows that only now have a time.
  /// Catches in [undated] that still have none are left out too: they came from
  /// an archive, where nothing says which day they were.
  Future<SyncedChanges> afterImport(
      {Iterable<int> pointTimes = const [],
      DateTime? since,
      DateTime? until,
      Set<String> undated = const {}}) async {
    if (since != null) await _dropOutside(since, until, undated);
    await _learnPeople();
    final catches = await refreshCatches();
    final tripIds = await rebuildTrips();
    final times = [...pointTimes, ...catches.added.map((c) => c.time?.millisecondsSinceEpoch).whereType<int>()];
    final touched = <int>{};
    if (times.isNotEmpty) {
      final trips = await this.trips();
      for (final t in times) {
        for (final trip in trips) {
          if (trip.stats.contains(t)) {
            touched.add(trip.id);
            break;
          }
        }
      }
    }
    assert(tripIds.containsAll(touched));
    _previewCache.clear();
    _notify();
    return SyncedChanges(
      newCatches: catches.added.length,
      undatedCatches: catches.added.where((c) => c.time == null).length,
      undoneCatches: catches.removed,
      tripIds: touched,
    );
  }

  static const _catchTypes = ['catch', 'undo'];

  static bool _outside(DateTime? t, DateTime? since, DateTime? until) =>
      t != null && (since != null && t.isBefore(since) || until != null && !t.isBefore(until));

  /// Removes the undated catches and battery readings that turn out to be from
  /// before [since], now that their boot's clock event is here. [until] is only
  /// for catches in [undated]: those of an archive.
  Future<void> _dropOutside(DateTime since, DateTime? until, Set<String> undated) async {
    final clocks = bootClocks(await _events(types: ['clock']));
    final batch = db.batch();
    for (final e in await _events(types: _catchTypes)) {
      if (e.time != null || e.boot == null || e.uptimeMs == null) continue;
      final t = dateFromClock(clocks[e.boot], e.uptimeMs!);
      final archived = undated.contains(e.key);
      if (t == null ? archived : _outside(t, until == null || archived ? since : null, archived ? until : null)) {
        batch.delete('events', where: 'key = ?', whereArgs: [e.key]);
      }
    }
    if (until == null) {
      for (final MapEntry(key: boot, value: c) in clocks.entries) {
        final cut = c.uptimeMs - c.time.difference(since).inMilliseconds;
        batch.delete('power', where: 't IS NULL AND boot = ? AND uptime_ms < ?', whereArgs: [boot, cut]);
      }
    }
    await batch.commit(noResult: true);
  }

  Future<List<LogEvent>> _events({List<String>? types}) async => [
        for (final r in await db.query('events',
            where: types == null ? null : 'type IN (${List.filled(types.length, '?').join(', ')})',
            whereArgs: types,
            orderBy: 'id'))
          LogEvent(
            key: r['key'] as String,
            time: r['t'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['t'] as int, isUtc: true),
            boot: r['boot'] as int?,
            uptimeMs: r['uptime_ms'] as int?,
            type: r['type'] as String,
            button: r['button'] as int?,
            personId: r['person_id'] as int?,
            name: r['name'] as String?,
            lat: (r['lat'] as num?)?.toDouble(),
            lon: (r['lon'] as num?)?.toDouble(),
            fixAgeS: r['fix_age'] as int?,
            detail: r['detail'] as String,
          )
      ];

  /// Brings the catches table in line with the events: adds new catches,
  /// dates ones whose boot got GPS time later, renames them after their
  /// person, and removes undone ones. Catches from older syncs (protocol v4
  /// and before) are kept, and a migrated copy of one isn't added twice.
  Future<({List<DerivedCatch> added, int removed})> refreshCatches() async {
    final derived = deriveCatches(await _events(types: ['catch', 'undo', 'clock']));
    final names = {for (final p in await people()) p.id: p.name};
    final existing = {
      for (final r in await db.query('catches', where: 'event_key IS NOT NULL')) r['event_key'] as String: r
    };
    final added = <DerivedCatch>[];
    var removed = 0;
    await db.transaction((txn) async {
      final want = <String>{};
      for (final c in derived) {
        want.add(c.key);
        final angler = (c.personId != null ? names[c.personId] : null) ?? c.name;
        final row = {
          't': c.time?.millisecondsSinceEpoch,
          'angler': angler,
          'lat': c.lat,
          'lon': c.lon,
          'fix_age': c.fixAgeS,
          'event_key': c.key,
          'person_id': c.personId,
          'button': c.button,
        };
        final old = existing[c.key];
        if (old != null) {
          if (old['t'] != row['t'] || old['angler'] != angler || old['person_id'] != c.personId) {
            await txn.update('catches', row, where: 'id = ?', whereArgs: [old['id']]);
          }
          continue;
        }
        // The same catch from an older sync (same time and angler): adopt it.
        if (c.time != null) {
          final same = await txn.query('catches',
              where: 't = ? AND angler = ? AND event_key IS NULL',
              whereArgs: [c.time!.millisecondsSinceEpoch, angler],
              limit: 1);
          if (same.isNotEmpty) {
            await txn.update('catches', row, where: 'id = ?', whereArgs: [same.first['id']]);
            continue;
          }
        }
        final id = await txn.insert('catches', row, conflictAlgorithm: ConflictAlgorithm.ignore);
        if (id != 0) added.add(c);
      }
      for (final e in existing.entries) {
        if (want.contains(e.key)) continue;
        await txn.delete('catches', where: 'id = ?', whereArgs: [e.value['id']]);
        removed++;
      }
    });
    return (added: added, removed: removed);
  }

  // ---- Anglers ----

  /// Everyone the logger or this phone has known, by permanent person id.
  Future<List<Person>> people() async => [
        for (final r in await db.query('people', orderBy: 'id'))
          Person(r['id'] as int, r['name'] as String, r['colour'] as int)
      ];

  /// Who is on each button, in button order: the list waiting to go to the
  /// logger if there is one, otherwise the logger's latest. Empty before the
  /// first sync.
  Future<List<Person>> buttons() async {
    final raw = await _setting(_buttonsPendingKey) ?? await _setting(_buttonsKey);
    if (raw == null) return [];
    return [for (final m in jsonDecode(raw) as List) Person.fromJson(m as Map<String, Object?>)];
  }

  /// A change to the buttons made on this phone, not yet on the logger.
  Future<bool> buttonsPending() async => await _setting(_buttonsPendingKey) != null;

  /// Sets who is on each button. It goes to the logger at the next sync.
  /// Someone new has id 0 until the logger gives them one.
  Future<void> setButtons(List<Person> list) async {
    await _setSetting(db, _buttonsPendingKey, jsonEncode([for (final p in list) p.toJson()]));
    _notify();
  }

  /// The logger's anglers, as it reported them in a sync. Clears a pending
  /// change once the logger has it.
  Future<void> anglersFromLogger(List<PersonEvent> list, {bool delivered = false}) async {
    final buttons = [for (final e in list) Person(e.personId, e.name, e.colour)];
    final renamed = await db.transaction((txn) async {
      var renamed = false;
      for (final p in buttons) {
        final old = await txn.query('people', where: 'id = ?', whereArgs: [p.id]);
        if (old.isNotEmpty && old.first['name'] != p.name) renamed = true;
        await txn.insert('people', {'id': p.id, 'name': p.name, 'colour': p.colour},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await _setSetting(txn, _buttonsKey, jsonEncode([for (final p in buttons) p.toJson()]));
      if (delivered) await _setSetting(txn, _buttonsPendingKey, null);
      return renamed;
    });
    if (renamed) await _renameCatches();
    _notify();
  }

  /// People from `anglers` events: anyone not yet known (an older name never
  /// overwrites a newer one, since events are read in order and the logger's
  /// own list in [anglersFromLogger] wins).
  Future<void> _learnPeople() async {
    final known = {for (final p in await people()) p.id};
    final seen = <int, (String, int)>{};
    for (final e in await _events(types: ['anglers'])) {
      for (final a in parseAnglersDetail(e.detail)) {
        final colour = loggerColourNames.indexOf(a.colour);
        seen[a.personId] = (a.name, colour < 0 ? 0 : colour);
      }
    }
    final batch = db.batch();
    seen.forEach((id, v) {
      if (!known.contains(id)) batch.insert('people', {'id': id, 'name': v.$1, 'colour': v.$2});
    });
    await batch.commit(noResult: true);
  }

  /// After a rename: every catch takes its person's current name.
  Future<void> _renameCatches() async {
    await db.execute('UPDATE catches SET angler = (SELECT name FROM people WHERE people.id = catches.person_id) '
        'WHERE person_id IN (SELECT id FROM people)');
    await db.delete('trips'); // their catch counts are by name
    await rebuildTrips();
    _previewCache.clear();
  }

  Map<String, Object?> _pointRow(TrackPoint pt, int? fileId) => {
        't': pt.t,
        'lat': pt.lat,
        'lon': pt.lon,
        'alt': pt.altM,
        'speed': pt.speedKmh,
        'course': pt.courseDeg,
        'hdop': pt.hdop,
        'sats': pt.sats,
        'file_id': fileId,
      };
}

/// Someone who fishes: the logger's permanent person id (0 for someone new
/// the logger hasn't given an id yet), their name and logger colour number.
class Person {
  const Person(this.id, this.name, this.colour);
  final int id;
  final String name;
  final int colour;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'colour': colour};
  factory Person.fromJson(Map<String, Object?> m) => Person(m['id'] as int, m['name'] as String, m['colour'] as int);
}

/// What one piece added.
class PieceResult {
  PieceResult(this.stream, this.day, this.bytes);
  final LogStream stream;
  final int day;
  final int bytes;
  int newPoints = 0;
  int events = 0;
  int power = 0;
  int badRows = 0;

  /// Times of the track points read, to find the trips they're in.
  final List<int> times = [];

  /// The local days its rows are from, as yyyymmdd. [day] is the logger's file,
  /// which goes by UTC: 27 December's runs until 11 am on the 28th in Sydney.
  final Set<int> days = {};

  /// Keys of the catch and undo rows with no time.
  final Set<String> undated = {};
}

/// What a sync changed, once the catches and trips were worked out.
class SyncedChanges {
  const SyncedChanges({
    required this.newCatches,
    required this.undatedCatches,
    required this.undoneCatches,
    required this.tripIds,
  });
  final int newCatches;
  final int undatedCatches;
  final int undoneCatches;
  final Set<int> tripIds;
}

/// The home geofence: a centre and a radius in metres.
class HomeSetting {
  const HomeSetting({required this.lat, required this.lon, this.radiusM = defaultHomeRadiusM}) : set = true;
  const HomeSetting.cleared()
      : set = false,
        lat = 0,
        lon = 0,
        radiusM = 0;

  final bool set;
  final double lat;
  final double lon;
  final int radiusM;

  static HomeSetting fromJson(Map<String, dynamic> j) => j['set'] == true
      ? HomeSetting(
          lat: (j['lat'] as num).toDouble(), lon: (j['lon'] as num).toDouble(), radiusM: (j['r'] as num).toInt())
      : const HomeSetting.cleared();

  Map<String, Object> toJson() => set ? {'set': true, 'lat': lat, 'lon': lon, 'r': radiusM} : {'set': false};
}

/// The fence's starting radius (FENCE_DEFAULT_RADIUS_M on the logger). A trip
/// starts 100 m past it, after 2 minutes out there.
const int defaultHomeRadiusM = 100;
