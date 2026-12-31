import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:typed_data';

import 'drifts.dart';
import 'geo.dart';
import 'log_csv.dart';
import 'place_time.dart';
import 'stops.dart';
import 'ways.dart';

/// Where the replay page lives (web/replay/index.html in this repo). The link
/// carries the whole session after the '#', so the page needs no server and
/// nothing about the session reaches the host: browsers never send the part
/// after '#'.
///
/// Served by GitHub Pages from this repo (turned on 2026-12-11). A build can
/// point elsewhere with --dart-define=REPLAY_PAGE_URL=...
const String replayPageUrl = String.fromEnvironment(
  'REPLAY_PAGE_URL',
  defaultValue: 'https://jasonshelley.github.io/gps-logger/web/replay/',
);

/// Format version, the first byte before compression. web/replay/index.html
/// reads the same layout (docs/replay.md).
const int replayFormat = 1;

/// A session as the replay page needs it: the track, who was fishing (in
/// logger button order, which sets their colours) and when each fish came in.
class ReplaySession {
  ReplaySession({required this.start, required this.utcOffset, required this.anglers, required this.points, required this.catches, this.ways = const []});
  final DateTime start; // UTC
  final Duration utcOffset; // the offset where it was, at the start, for local times
  final List<String> anglers;
  final List<ReplayPoint> points;
  final List<ReplayCatch> catches;

  /// Boat, car or on foot, and from when. Empty when it isn't known.
  final List<Way> ways;
}

class ReplayPoint {
  const ReplayPoint(this.time, this.lat, this.lon);
  final DateTime time;
  final double lat;
  final double lon;
}

class ReplayCatch {
  const ReplayCatch(this.angler, this.time);
  final int angler; // index into anglers
  final DateTime time;
}

/// The logged points thinned for the link: a point is kept when the boat has
/// moved [minMetres] from the last kept one or [maxGap] has passed. On foot it's a
/// fifth of that, 2 m as a rule, as where exactly they stood is the point. The
/// first and last points are always kept, and so is each change of [ways] and
/// each of [times] (in ms). At one fix a second this takes a five-hour session from about
/// 18,000 points to a few thousand.
List<ReplayPoint> thinTrack(List<TrackPoint> pts, {double minMetres = 10, Duration maxGap = const Duration(seconds: 30), List<Way> ways = const [], Iterable<int> times = const []}) {
  final changes = {for (final w in ways) w.t, ...times};
  final footMetres = minMetres * walkStepM / 10;
  final out = <ReplayPoint>[];
  TrackPoint? last;
  for (var i = 0; i < pts.length; i++) {
    final p = pts[i];
    final keep = last == null ||
        changes.contains(p.t) ||
        i == pts.length - 1 ||
        p.time.difference(last.time) >= maxGap ||
        haversineM(last.lat, last.lon, p.lat, p.lon) >= (wayAt(ways, p.t) == By.foot ? footMetres : minMetres);
    if (keep) {
      out.add(ReplayPoint(p.time, p.lat, p.lon));
      last = p;
    }
  }
  return out;
}

/// The session from the trip's points and catches. Catches without a time
/// (pressed before the GPS ever gave the date) can't be placed and are left out.
ReplaySession replaySessionFrom({
  required List<TrackPoint> points,
  required List<CatchEvent> catches,
  required List<String> anglers,
  double minMetres = 10,
  Duration maxGap = const Duration(seconds: 30),
  List<Way> ways = const [],
}) {
  final names = [...anglers];
  for (final c in catches) {
    if (!names.contains(c.angler)) names.add(c.angler);
  }
  final timed = [
    for (final c in catches)
      if (c.time != null) ReplayCatch(names.indexOf(c.angler), c.time!.toUtc()),
  ]..sort((a, b) => a.time.compareTo(b.time));
  final thin = thinTrack(points, minMetres: minMetres, maxGap: maxGap, ways: ways);
  final start = thin.isNotEmpty ? thin.first.time : (timed.isNotEmpty ? timed.first.time : DateTime.now().toUtc());
  return ReplaySession(
    start: start.toUtc(),
    utcOffset: _localAt(points, start).timeZoneOffset,
    anglers: names,
    points: thin,
    catches: timed,
    ways: ways,
  );
}

/// [t] on the clock where the session was, at the middle of its [points] as in
/// TripStats.at, so the replay and the app show the same times.
DateTime _localAt(List<TrackPoint> points, DateTime t) {
  final b = GeoBounds.of([for (final p in points) (p.lat, p.lon)]);
  return placeTime(t.millisecondsSinceEpoch, b?.centerLat, b?.centerLon);
}

int _sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
int _e5(double deg) => (deg * 1e5).round();

/// The part after '#': the session packed, deflated and base64url'd.
String encodeReplay(ReplaySession s) {
  final w = _Writer()
    ..byte(replayFormat)
    ..uint(_sec(s.start))
    ..sint(s.utcOffset.inMinutes)
    ..uint(s.anglers.length);
  for (final a in s.anglers) {
    w.text(a);
  }
  w.uint(s.points.length);
  var t = _sec(s.start), lat = 0, lon = 0;
  for (final p in s.points) {
    final pt = _sec(p.time), pla = _e5(p.lat), plo = _e5(p.lon);
    w
      ..sint(pt - t)
      ..sint(pla - lat)
      ..sint(plo - lon);
    t = pt;
    lat = pla;
    lon = plo;
  }
  w.uint(s.catches.length);
  var ct = _sec(s.start);
  for (final c in s.catches) {
    final cs = _sec(c.time);
    w
      ..uint(c.angler)
      ..sint(cs - ct);
    ct = cs;
  }
  // Last, so a page from before this reads the rest and stops short of it.
  if (s.ways.isNotEmpty) {
    w.uint(s.ways.length);
    var wt = _sec(s.start);
    for (final x in s.ways) {
      w
        ..uint(x.by.index)
        ..sint(x.t ~/ 1000 - wt);
      wt = x.t ~/ 1000;
    }
  }
  final packed = ZLibCodec(raw: true, level: 9).encode(w.bytes());
  return base64Url.encode(packed).replaceAll('=', '');
}

/// The full link to send.
String replayLink(ReplaySession s, {String base = replayPageUrl}) => '$base#${encodeReplay(s)}';

/// Reads [encodeReplay]'s output back (for tests; the page has its own reader).
ReplaySession decodeReplay(String data) {
  final pad = (4 - data.length % 4) % 4;
  final raw = ZLibCodec(raw: true).decode(base64Url.decode(data + '=' * pad));
  final r = _Reader(Uint8List.fromList(raw));
  final v = r.byte();
  if (v != replayFormat) throw FormatException('replay format $v');
  final start = r.uint();
  final off = r.sint();
  final anglers = [for (var i = r.uint(); i > 0; i--) r.text()];
  final points = <ReplayPoint>[];
  var t = start, lat = 0, lon = 0;
  for (var i = r.uint(); i > 0; i--) {
    t += r.sint();
    lat += r.sint();
    lon += r.sint();
    points.add(ReplayPoint(DateTime.fromMillisecondsSinceEpoch(t * 1000, isUtc: true), lat / 1e5, lon / 1e5));
  }
  final catches = <ReplayCatch>[];
  var ct = start;
  for (var i = r.uint(); i > 0; i--) {
    final a = r.uint();
    ct += r.sint();
    catches.add(ReplayCatch(a, DateTime.fromMillisecondsSinceEpoch(ct * 1000, isUtc: true)));
  }
  final ways = <Way>[];
  var wt = start;
  for (var i = r.done ? 0 : r.uint(); i > 0; i--) {
    final by = By.values[r.uint()];
    wt += r.sint();
    ways.add(Way(wt * 1000, by));
  }
  return ReplaySession(
    start: DateTime.fromMillisecondsSinceEpoch(start * 1000, isUtc: true),
    utcOffset: Duration(minutes: off),
    anglers: anglers,
    points: points,
    catches: catches,
    ways: ways,
  );
}

class _Writer {
  final _b = BytesBuilder();
  void byte(int v) => _b.addByte(v);
  void uint(int v) {
    while (v >= 0x80) {
      _b.addByte((v & 0x7f) | 0x80);
      v >>= 7;
    }
    _b.addByte(v);
  }

  void sint(int v) => uint(v >= 0 ? v * 2 : -v * 2 - 1);
  void text(String s) {
    final u = utf8.encode(s);
    uint(u.length);
    _b.add(u);
  }

  Uint8List bytes() => _b.toBytes();
}

class _Reader {
  _Reader(this._d);
  final Uint8List _d;
  var _i = 0;
  bool get done => _i >= _d.length;
  int byte() => _d[_i++];
  int uint() {
    var v = 0, shift = 0;
    while (true) {
      final b = _d[_i++];
      v += (b & 0x7f) << shift;
      if (b < 0x80) return v;
      shift += 7;
    }
  }

  int sint() {
    final u = uint();
    return u.isEven ? u ~/ 2 : -(u + 1) ~/ 2;
  }

  String text() {
    final n = uint();
    final s = utf8.decode(_d.sublist(_i, _i + n));
    _i += n;
    return s;
  }
}

/// The link for this trip, thinned harder (10 m/30 s, doubling up to
/// 160 m/8 min) until it's no longer than [maxLength], so a long day still
/// fits the shortener. Returns the coarsest try if none fits.
String replayLinkWithin({
  required List<TrackPoint> points,
  required List<CatchEvent> catches,
  required List<String> anglers,
  required int maxLength,
  List<Way> ways = const [],
  String base = replayPageUrl,
}) {
  var link = '';
  // without the GPS's wander where they stopped, as the app draws it
  final drawn = drawnTrack(points, [for (final c in catches) if (c.t != null) c.t!], ways);
  for (final k in const [1, 2, 4, 8, 16]) {
    final s = replaySessionFrom(
        points: drawn, catches: catches, anglers: anglers, minMetres: 10.0 * k, maxGap: Duration(seconds: 30 * k), ways: ways);
    link = replayLink(s, base: base);
    if (link.length <= maxLength) break;
  }
  return link;
}
