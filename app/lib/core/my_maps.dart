/// Old trips from Google My Maps: reads the KML Google gives for a map made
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

import 'geo.dart';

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
  const OldTrack(this.start, this.duration, this.points);
  final DateTime start; // UTC
  final Duration duration;
  final List<(double lat, double lon)> points;

  /// Estimated: the points are taken as evenly spaced in time.
  DateTime timeOf(int i) => points.length < 2
      ? start
      : start.add(Duration(seconds: (duration.inSeconds * i / (points.length - 1)).round()));
}

/// A named pin that isn't a track's start or end: taken as a catch by [name].
class OldPin {
  const OldPin(this.name, this.lat, this.lon, this.track);
  final String name;
  final double lat;
  final double lon;

  /// The track in the pin's own layer, or null if the layer has none.
  final OldTrack? track;
}

class OldTrip {
  const OldTrip({required this.mid, required this.title, required this.tracks, required this.pins});
  final String mid;
  final String title;
  final List<OldTrack> tracks; // by start time
  final List<OldPin> pins;

  DateTime get start => tracks.first.start;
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
    final rows = <String>['type,time_utc,lat,lon,speed_kmh,hdop,comment'];
    String stamp(DateTime t) => '${t.add(shift).toIso8601String().split('.').first}Z';

    // Whole seconds, always going forward: one track can start in the same
    // second as the last one ended, and a point's time is its key.
    final timed = <OldTrack, List<DateTime>>{};
    DateTime? prev;
    for (final tr in tracks) {
      final times = <DateTime>[];
      for (var i = 0; i < tr.points.length; i++) {
        var t = tr.timeOf(i);
        if (prev != null && !t.isAfter(prev)) t = prev.add(const Duration(seconds: 1));
        times.add(t);
        prev = t;
      }
      timed[tr] = times;
      for (var i = 0; i < times.length; i++) {
        final (lat, lon) = tr.points[i];
        // Speed over a few points either side, from the estimated times.
        // HDOP isn't known; 1.0 (a good fix) lets the movement rule count it.
        final a = math.max(0, i - 2), b = math.min(times.length - 1, i + 2);
        var m = 0.0;
        for (var j = a; j < b; j++) {
          m += haversineM(tr.points[j].$1, tr.points[j].$2, tr.points[j + 1].$1, tr.points[j + 1].$2);
        }
        final s = times[b].difference(times[a]).inSeconds;
        final kmh = s == 0 ? 0.0 : m / s * 3.6;
        rows.add('track,${stamp(times[i])},$lat,$lon,${kmh.toStringAsFixed(1)},1.0,');
      }
    }

    final used = <(String, DateTime)>{};
    for (final p in pins) {
      var best = double.infinity;
      late DateTime at;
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
      rows.add('catch,${stamp(at)},${p.lat},${p.lon},,,${p.name} catch');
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
    final layerPins = <(String, double, double)>[];
    for (final pm in layer.findElements('Placemark')) {
      final name = _clean(pm.getElement('name')?.innerText ?? '');
      final desc = pm.getElement('description')?.innerText ?? '';
      final line = pm.findAllElements('LineString').firstOrNull;
      final point = pm.findAllElements('Point').firstOrNull;
      if (line != null) {
        final pts = _coords(line);
        final start = parseMyMapsDate(desc);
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
/// know is read as the phone's own.
DateTime? parseMyMapsDate(String s) {
  final m = _date.firstMatch(s);
  if (m == null) return null;
  final month = _months.indexOf(m[1]!.toLowerCase()) + 1;
  if (month == 0) return null;
  final day = int.parse(m[2]!), year = int.parse(m[3]!);
  final hour = int.parse(m[4]!) % 12 + (m[6] == 'P' ? 12 : 0);
  final minute = int.parse(m[5]!);
  var offset = _zones[m[7]];
  if (offset == null) return DateTime(year, month, day, hour, minute).toUtc();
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
