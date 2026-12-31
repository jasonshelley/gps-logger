/// Old trips from GPX files or Google My Maps.
///
/// A GPX file has the time of every point, so it's used as it is (parseGpx).
/// Its pins have no time, but a pin dropped by the logger sits exactly on a
/// logged point, so that point's time is the catch's.
///
/// My Maps: reads the KML Google gives for a map made
/// from GPX tracks and turns it into the logger's CSV, so it imports like any
/// other log (docs/app.md, "Old trips").
///
/// My Maps throws away the time of each point. It keeps when each track
/// started and how long it took, so the points are spread evenly over that,
/// and a catch pin gets the time of the nearest point on its track. Those
/// times are estimates, and the app says so.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import 'crc32.dart';
import 'geo.dart';
import 'place_time.dart';
import 'trips.dart' show tripGap;

/// Something about the link or the map that the person can act on.
class MyMapsException implements Exception {
  const MyMapsException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The map id in a My Maps link (edit, viewer or share), or null.
String? myMapsId(String link) {
  final uri = Uri.tryParse(link.trim());
  if (uri == null || !(uri.host == 'google.com' || uri.host.endsWith('.google.com'))) return null;
  if (!uri.path.startsWith('/maps/d/')) return null;
  final mid = uri.queryParameters['mid'];
  return mid != null && RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(mid) ? mid : null;
}

/// Downloads map [mid]. Works without signing in when the map is shared by link.
Future<OldTrip> fetchMyMap(http.Client client, String mid) async {
  final http.Response r;
  try {
    r = await client
        .get(Uri.https('www.google.com', '/maps/d/kml', {'mid': mid, 'forcekml': '1'}))
        .timeout(const Duration(seconds: 30));
  } catch (_) {
    throw const MyMapsException("Couldn't reach Google. Check the phone has a signal and try again.");
  }
  final body = utf8.decode(r.bodyBytes, allowMalformed: true);
  // A private map answers with a refusal or the sign-in page, not KML.
  if (r.statusCode != 200 || !body.contains('<kml')) {
    throw const MyMapsException(
        "Google wouldn't give this map to the app. In My Maps, tap Share and turn on "
        '"Anyone with this link can view", then try again.');
  }
  return parseMyMap(body, mid: mid);
}

class OldTrack {
  const OldTrack(this.start, this.duration, this.points)
      : times = null,
        speedsKmh = null,
        courses = null,
        alts = null;

  /// From a GPX file: every point's own time, and what else it recorded.
  OldTrack.timed(this.points, List<DateTime> this.times, {this.speedsKmh, this.courses, this.alts})
      : start = times.first,
        duration = times.last.difference(times.first);

  final DateTime start; // UTC
  final Duration duration;
  final List<(double lat, double lon)> points;
  final List<DateTime>? times;
  final List<double?>? speedsKmh;
  final List<double?>? courses;
  final List<double?>? alts;

  /// The point's own time, or an estimate: the points taken as evenly spaced.
  DateTime timeOf(int i) => times != null
      ? times![i]
      : points.length < 2
      ? start
      : start.add(Duration(seconds: (duration.inSeconds * i / (points.length - 1)).round()));
}

/// A named pin that isn't a track's start or end: taken as a catch by [name].
class OldPin {
  const OldPin(this.name, this.lat, this.lon, this.track, {this.time});
  final String name;
  final double lat;
  final double lon;

  /// The track in the pin's own layer, or null if the layer has none.
  final OldTrack? track;

  /// When it was dropped, if the file says.
  final DateTime? time;
}

class OldTrip {
  const OldTrip({required this.mid, required this.title, required this.tracks, required this.pins, this.lostPins = 0});

  /// Pins left out because they have no position (0, 0: dropped before the GPS had a fix).
  final int lostPins;

  /// The map's id, or [gpxPrefix] and a checksum for GPX files.
  final String mid;
  static const gpxPrefix = 'gpx-';
  bool get fromGpx => mid.startsWith(gpxPrefix);
  final String title;
  final List<OldTrack> tracks; // by start time
  final List<OldPin> pins;

  DateTime get start => tracks.first.start;

  /// [t] on the clock where the trip started.
  DateTime local(DateTime t) =>
      placeTime(t.millisecondsSinceEpoch, tracks.first.points.first.$1, tracks.first.points.first.$2);
  DateTime get end => tracks.map((t) => t.start.add(t.duration)).reduce((a, b) => a.isAfter(b) ? a : b);
  int get pointCount => tracks.fold(0, (n, t) => n + t.points.length);

  Map<String, int> get catchesByAngler {
    final out = <String, int>{};
    for (final p in pins) {
      out[p.name] = (out[p.name] ?? 0) + 1;
    }
    return out;
  }

  /// The trip as a logger CSV, moved by [shift] (to correct a wrong date).
  Uint8List toCsv({Duration shift = Duration.zero}) {
    final rows = <String>['type,time_utc,lat,lon,alt_m,speed_kmh,course_deg,hdop,comment'];
    String stamp(DateTime t) => '${t.add(shift).toIso8601String().split('.').first}Z';

    // Whole seconds, always going forward: one track can start in the same
    // second as the last one ended, and a point's time is its key.
    final timed = <OldTrack, List<DateTime>>{};
    DateTime? prev;
    for (final tr in tracks) {
      final times = <DateTime>[];
      for (var i = 0; i < tr.points.length; i++) {
        var t = tr.timeOf(i);
        t = DateTime.fromMillisecondsSinceEpoch(t.millisecondsSinceEpoch ~/ 1000 * 1000, isUtc: true);
        if (prev != null && !t.isAfter(prev)) t = prev.add(const Duration(seconds: 1));
        times.add(t);
        prev = t;
      }
      timed[tr] = times;
      for (var i = 0; i < times.length; i++) {
        final (lat, lon) = tr.points[i];
        // The recorded speed, or one worked out over a few points either side.
        // HDOP isn't known; 1.0 (a good fix) lets the movement rule count it.
        final a = math.max(0, i - 2), b = math.min(times.length - 1, i + 2);
        var m = 0.0;
        for (var j = a; j < b; j++) {
          m += haversineM(tr.points[j].$1, tr.points[j].$2, tr.points[j + 1].$1, tr.points[j + 1].$2);
        }
        final s = times[b].difference(times[a]).inSeconds;
        final kmh = tr.speedsKmh?[i] ?? (s == 0 ? 0.0 : m / s * 3.6);
        rows.add('track,${stamp(times[i])},$lat,$lon,${tr.alts?[i]?.toStringAsFixed(1) ?? ''},'
            '${kmh.toStringAsFixed(1)},${tr.courses?[i]?.toStringAsFixed(1) ?? ''},1.0,');
      }
    }

    final used = <(String, DateTime)>{};
    for (final p in pins) {
      var best = double.infinity;
      late DateTime at;
      if (p.time case final own?) {
        at = DateTime.fromMillisecondsSinceEpoch(own.millisecondsSinceEpoch ~/ 1000 * 1000, isUtc: true);
        best = -1;
      }
      for (final tr in p.track != null ? [p.track!] : tracks) {
        for (var i = 0; i < tr.points.length; i++) {
          final d = haversineM(p.lat, p.lon, tr.points[i].$1, tr.points[i].$2);
          if (d < best) {
            best = d;
            at = timed[tr]![i];
          }
        }
      }
      while (!used.add((p.name, at))) {
        at = at.add(const Duration(seconds: 1));
      }
      rows.add('catch,${stamp(at)},${p.lat},${p.lon},,,,,${p.name} catch');
    }
    return latin1.encode('${rows.join('\n')}\n');
  }
}

OldTrip parseMyMap(String kml, {required String mid}) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(kml);
  } on XmlException {
    throw const MyMapsException("Couldn't read the map Google sent.");
  }
  final root = doc.rootElement.getElement('Document');
  if (root == null) throw const MyMapsException("Couldn't read the map Google sent.");

  final tracks = <OldTrack>[];
  final pins = <OldPin>[];
  var undated = 0;
  // Each GPX file is a layer (Folder). A map with one layer can have none.
  final folders = root.findElements('Folder').toList();
  for (final layer in folders.isEmpty ? [root] : folders) {
    OldTrack? layerTrack;
    // A layer has the name of the file it was made from.
    final oldLogger = _oldLoggerFile.hasMatch(layer.getElement('name')?.innerText.trim() ?? '');
    final layerPins = <(String, double, double)>[];
    for (final pm in layer.findElements('Placemark')) {
      final name = _clean(pm.getElement('name')?.innerText ?? '');
      final desc = pm.getElement('description')?.innerText ?? '';
      final line = pm.findAllElements('LineString').firstOrNull;
      final point = pm.findAllElements('Point').firstOrNull;
      if (line != null) {
        final pts = _coords(line);
        var start = parseMyMapsDate(desc, pts.firstOrNull);
        if (start != null && oldLogger && pts.isNotEmpty) start = oldLoggerTime(start, pts.first);
        final duration = _duration(desc);
        if (pts.length < 2) continue;
        if (start == null || duration == null) {
          undated++;
          continue;
        }
        final t = OldTrack(start, duration, pts);
        tracks.add(t);
        layerTrack ??= t;
      } else if (point != null && !_endpoint.hasMatch(name)) {
        final c = _coords(point);
        if (c.isNotEmpty) layerPins.add((name.isEmpty ? 'Catch' : name, c.first.$1, c.first.$2));
      }
    }
    for (final (name, lat, lon) in layerPins) {
      pins.add(OldPin(name, lat, lon, layerTrack));
    }
  }
  if (tracks.isEmpty) {
    throw MyMapsException(undated > 0
        ? "This map's tracks have no date or time, so the app can't place them."
        : 'This map has no tracks in it.');
  }
  tracks.sort((a, b) => a.start.compareTo(b.start));
  final title = _clean(root.getElement('name')?.innerText ?? '');
  return OldTrip(mid: mid, title: title.isEmpty ? 'Old trip' : title, tracks: tracks, pins: pins);
}

/// Reads GPX [files] (name, text) picked together, split into trips wherever
/// there's a break of more than [tripGap]: the old logger wrote a file an hour.
/// Files with no points in them are skipped.
List<OldTrip> parseGpx(List<(String, String)> files) {
  final found = <(OldTrack, String, List<OldPin>)>[];
  final loosePins = <OldPin>[];
  final lost = <OldTrack, int>{};
  var untimed = false;
  for (final (name, text) in files) {
    final XmlElement root;
    try {
      root = XmlDocument.parse(text.replaceFirst('\ufeff', '').trim()).rootElement;
    } on XmlException {
      throw MyMapsException("Couldn't read $name.");
    }
    if (root.localName != 'gpx') throw MyMapsException("$name isn't a GPX file.");
    final oldLogger = _child(root, 'name') == 'JPI4 Track';
    double? number(XmlElement e, String tag) => double.tryParse(_child(e, tag) ?? '');

    final tracks = <OldTrack>[];
    for (final trk in root.descendantElements.where((e) => e.localName == 'trk')) {
      final pts = <(DateTime, (double, double), double?, double?, double?)>[];
      for (final e in trk.descendantElements.where((e) => e.localName == 'trkpt')) {
        final at = _latLon(e);
        var t = DateTime.tryParse(_child(e, 'time') ?? '');
        if (at == null) continue;
        if (t != null && oldLogger) t = oldLoggerTime(t, at);
        if (t == null) {
          untimed = true;
          continue;
        }
        // GPX 1.0's own speed is in m/s. The old logger wrote km/h, and a
        // course of 0 when it had none.
        final ms = number(e, 'speed');
        final course = number(e, 'trueCourse') ?? number(e, 'course');
        pts.add((
          t.toUtc(), at, number(e, 'speedKmh') ?? (ms == null ? null : ms * 3.6), //
          course == 0 ? null : course, number(e, 'ele'),
        ));
      }
      if (pts.isEmpty) continue;
      pts.sort((a, b) => a.$1.compareTo(b.$1));
      tracks.add(OldTrack.timed([for (final p in pts) p.$2], [for (final p in pts) p.$1],
          speedsKmh: [for (final p in pts) p.$3], courses: [for (final p in pts) p.$4], alts: [for (final p in pts) p.$5]));
    }
    final pins = <OldPin>[];
    for (final e in root.childElements.where((e) => e.localName == 'wpt')) {
      final at = _latLon(e);
      final pin = _clean(_child(e, 'name') ?? '');
      if (at == null || _endpoint.hasMatch(pin)) continue;
      if (at == (0.0, 0.0)) {
        if (tracks.isNotEmpty) lost[tracks.first] = (lost[tracks.first] ?? 0) + 1;
        continue;
      }
      pins.add(OldPin(pin.isEmpty ? 'Catch' : pin, at.$1, at.$2, tracks.length == 1 ? tracks.single : _nearest(tracks, at),
          time: DateTime.tryParse(_child(e, 'time') ?? '')?.toUtc()));
    }
    if (tracks.isEmpty) loosePins.addAll(pins);
    final title = _clean(name.replaceFirst(RegExp(r'\.(gpx|xml)$', caseSensitive: false), ''));
    for (final t in tracks) {
      found.add((t, title, [for (final p in pins) if (p.track == t) p]));
    }
  }
  if (found.isEmpty) {
    throw MyMapsException(untimed
        ? "These tracks have no times, so the app can't place them."
        : 'There are no tracks in what you picked.');
  }
  if (loosePins.isNotEmpty) {
    throw const MyMapsException('One of the files has pins but no track. Pick it together with its track in one file.');
  }
  found.sort((a, b) => a.$1.start.compareTo(b.$1.start));
  final out = <OldTrip>[];
  var group = <(OldTrack, String, List<OldPin>)>[];
  void close() {
    // One track point on its own isn't a trip.
    if (group.fold(0, (n, g) => n + g.$1.points.length) > 1) {
      final tracks = [for (final g in group) g.$1];
      final (lat, lon) = tracks.first.points.first;
      final id = Crc32.of(utf8.encode('${tracks.first.start.toIso8601String()} $lat $lon'));
      out.add(OldTrip(
        mid: '${OldTrip.gpxPrefix}${id.toRadixString(16).padLeft(8, '0')}',
        title: group.first.$2.isEmpty ? 'Old trip' : group.first.$2,
        tracks: tracks,
        pins: [for (final g in group) ...g.$3],
        lostPins: group.fold(0, (n, g) => n + (lost[g.$1] ?? 0)),
      ));
    }
    group = [];
  }

  DateTime? end;
  for (final f in found) {
    if (end != null && f.$1.start.difference(end) > tripGap) {
      close();
      end = null;
    }
    group.add(f);
    final e = f.$1.start.add(f.$1.duration);
    if (end == null || e.isAfter(end)) end = e;
  }
  close();
  if (out.isEmpty) throw const MyMapsException('There are no tracks in what you picked.');
  return out;
}

/// The real time of a point from Jason's old logger ("JPI4 Track" files).
/// It wrote local time marked as UTC, and until midnight UTC (11 am in
/// daylight saving, 10 am otherwise) a date one day late. Worked out from
/// phone photos taken within metres of the track, and from a file whose date
/// steps back a day at 11:00. The zone is that of the point, [at].
DateTime oldLoggerTime(DateTime t, (double, double) at) {
  DateTime clock(int day) => fromPlaceClock(at.$1, at.$2, t.year, t.month, day, t.hour, t.minute, t.second);
  final local = clock(t.day);
  final late = Duration(hours: t.hour, minutes: t.minute, seconds: t.second) < local.timeZoneOffset;
  return (late ? clock(t.day - 1) : local).toUtc();
}

OldTrack? _nearest(List<OldTrack> tracks, (double, double) at) {
  OldTrack? best;
  var bestM = double.infinity;
  for (final t in tracks) {
    for (final (lat, lon) in t.points) {
      final d = haversineM(at.$1, at.$2, lat, lon);
      if (d < bestM) {
        bestM = d;
        best = t;
      }
    }
  }
  return best;
}

String? _child(XmlElement e, String tag) =>
    e.childElements.where((c) => c.localName == tag).firstOrNull?.innerText.trim();

(double, double)? _latLon(XmlElement e) {
  final lat = double.tryParse(e.getAttribute('lat') ?? ''), lon = double.tryParse(e.getAttribute('lon') ?? '');
  return lat == null || lon == null ? null : (lat, lon);
}

/// The name Jason's old logger gave its files.
final _oldLoggerFile = RegExp(r'^track\d{14}\.\d+\.gpx$');

final _endpoint = RegExp(r'^(start|end) of ', caseSensitive: false);

/// Fit for a CSV field and the importer's Latin-1.
String _clean(String s) => s
    .replaceAll(RegExp(r'[,\s]+'), ' ')
    .replaceAll(RegExp(r'[^\x20-\x7e\xa0-\xff]'), '')
    .trim();

List<(double, double)> _coords(XmlElement e) => [
      for (final c in (e.getElement('coordinates')?.innerText ?? '').trim().split(RegExp(r'\s+')))
        if (c.split(',') case [final lon, final lat, ...])
          if ((double.tryParse(lat), double.tryParse(lon)) case (final double la, final double lo)) (la, lo),
    ];

const _months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
const _zones = {
  'AEDT': 660, 'AEST': 600, 'ACDT': 630, 'ACST': 570, 'AWST': 480, //
  'NZDT': 780, 'NZST': 720, 'UTC': 0, 'GMT': 0,
};
final _date = RegExp(
    r'([A-Z][a-z]{2})[a-z]* (\d{1,2}), (\d{4}),?\s+(\d{1,2}):(\d{2})\s*([AP])M(?:\s+([A-Z]{3,4})(?:([+-]\d{1,2})(?::(\d{2}))?)?)?');

/// "Saturday, February 25, 2023, 5:40 PM AEDT" as UTC. A zone this doesn't
/// know is read as the one at [at].
DateTime? parseMyMapsDate(String s, [(double, double)? at]) {
  final m = _date.firstMatch(s);
  if (m == null) return null;
  final month = _months.indexOf(m[1]!.toLowerCase()) + 1;
  if (month == 0) return null;
  final day = int.parse(m[2]!), year = int.parse(m[3]!);
  final hour = int.parse(m[4]!) % 12 + (m[6] == 'P' ? 12 : 0);
  final minute = int.parse(m[5]!);
  var offset = _zones[m[7]];
  if (offset == null) return fromPlaceClock(at?.$1, at?.$2, year, month, day, hour, minute).toUtc();
  if (m[8] != null) {
    final h = int.parse(m[8]!);
    offset += h * 60 + (m[8]!.startsWith('-') ? -1 : 1) * int.parse(m[9] ?? '0');
  }
  return DateTime.utc(year, month, day, hour, minute).subtract(Duration(minutes: offset));
}

/// "Duration: 1 hours, 0 minutes, and 0 seconds".
Duration? _duration(String s) {
  final at = s.indexOf('Duration:');
  if (at < 0) return null;
  final text = s.substring(at + 9).split('<').first;
  int part(String unit) => int.parse(RegExp('(\\d+) $unit').firstMatch(text)?[1] ?? '0');
  final d = Duration(
      days: part('day'), hours: part('hour'), minutes: part('minute'), seconds: part('second'));
  return d > Duration.zero ? d : null;
}
