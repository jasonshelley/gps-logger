import 'dart:convert';
import 'dart:math' as math;

import '../core/geo.dart';
import '../core/place_time.dart';
import '../core/replay_link.dart';
import 'repository.dart';

/// What the TV score review shows (docs/tv-review.md): one session, and with it
/// its day, its trip and its year. Pure working out; the page itself is
/// assets/review/index.html and ui/tv_review_screen.dart shows it.

/// Sessions this far from home are a trip away; nearer ones are home fishing.
const double awayKm = 100;

/// Sessions of one trip away: within [awayKm] of each other, no more than
/// [tripBreak] between them, and all within [tripSpan] of the one opened.
const Duration tripBreak = Duration(days: 3);
const Duration tripSpan = Duration(days: 14);

(double, double)? _centre(Trip t) {
  final b = t.stats.bounds;
  return b == null ? null : (b.centerLat, b.centerLon);
}

bool _within((double, double)? a, (double, double)? b, double km) =>
    a != null && b != null && haversineM(a.$1, a.$2, b.$1, b.$2) <= km * 1000;

DateTime _localDay(Trip t) {
  final d = t.stats.start;
  return DateTime.utc(d.year, d.month, d.day);
}

/// The sessions that make up the same trip as [open], oldest first. Home fishing
/// goes by the day. Away (or with no home set), it's the sessions near each
/// other in place and time.
List<Trip> tripGroup(List<Trip> all, Trip open, HomeSetting? home) {
  final sorted = [...all]..sort((a, b) => a.stats.startMs.compareTo(b.stats.startMs));
  final homeAt = home != null && home.set ? (home.lat, home.lon) : null;
  bool atHome(Trip t) => _within(_centre(t), homeAt, awayKm);
  if (_centre(open) == null) return [open];
  if (atHome(open)) return [for (final t in sorted) if (atHome(t) && _localDay(t) == _localDay(open)) t];

  final near = [for (final t in sorted) if (!atHome(t) && _within(_centre(t), _centre(open), awayKm)) t];
  final at = near.indexWhere((t) => t.id == open.id);
  if (at < 0) return [open];
  bool joined(Trip a, Trip b) =>
      b.stats.startMs - a.stats.endMs <= tripBreak.inMilliseconds;
  bool inSpan(Trip t) => (t.stats.startMs - open.stats.startMs).abs() <= tripSpan.inMilliseconds;
  var lo = at, hi = at;
  while (lo > 0 && joined(near[lo - 1], near[lo]) && inSpan(near[lo - 1])) {
    lo--;
  }
  while (hi < near.length - 1 && joined(near[hi], near[hi + 1]) && inSpan(near[hi + 1])) {
    hi++;
  }
  return near.sublist(lo, hi + 1);
}

/// The two anglers the review is about, in button order: the two with the most
/// fish, or whoever is on the buttons. [names] is everyone, buttons first.
/// Anyone else comes back in the second list with their fish.
(List<String>, List<(String, int)>) reviewAnglers(List<String> names, Map<String, int> fish) {
  final all = [...names, for (final n in fish.keys) if (!names.contains(n)) n];
  final ranked = List.generate(all.length, (i) => i)
    ..sort((a, b) {
      final d = (fish[all[b]] ?? 0) - (fish[all[a]] ?? 0);
      return d != 0 ? d : a - b;
    });
  final two = ranked.take(2).toList()..sort();
  return (
    [for (final i in two) all[i], if (two.length < 2) 'Nobody', if (two.isEmpty) 'Nobody'],
    [for (final i in ranked.skip(2)) if ((fish[all[i]] ?? 0) > 0) (all[i], fish[all[i]]!)],
  );
}

/// A photo to show in the review: when it was taken and where the page gets it.
class ReviewPhoto {
  const ReviewPhoto(this.takenMs, this.url);
  final int takenMs;
  final String url;
}

/// Photos from a little before a session to half an hour after it belong to it,
/// as on the trip screen.
const Duration photosBefore = Duration(minutes: 5);
const Duration photosAfter = Duration(minutes: 30);

bool photoInSession(int takenMs, Trip t) =>
    takenMs >= t.stats.startMs - photosBefore.inMilliseconds && takenMs <= t.stats.endMs + photosAfter.inMilliseconds;

/// Taken on the session's date, where it happened (or in the session, if that
/// ran past midnight).
bool photoOnDay(int takenMs, Trip t) {
  final day = dayOf(t.stats.at(takenMs));
  return photoInSession(takenMs, t) || day >= dayOf(t.stats.start) && day <= dayOf(t.stats.end);
}

/// The session a photo goes with: the one it was taken in, else the nearest in
/// time on the same date. Null if none was that day.
Trip? sessionFor(int takenMs, Iterable<Trip> trips) {
  int off(Trip t) => math.max(0, math.max(t.stats.startMs - takenMs, takenMs - t.stats.endMs));
  Trip? best;
  for (final t in trips) {
    if (photoOnDay(takenMs, t) && (best == null || off(t) < off(best))) best = t;
  }
  return best;
}

/// The page's data (assets/review/index.html, "the data"), or null when the
/// opened session has no track to show:
///
///     {anglers: [a, b], left: [[name, fish]...], cur, year, now,
///      sessions: [{start, off, pts, catches, km, water, photos}...],
///      season: [{start, off, sc: [a, b], lat, lon, home}...]}
///
/// Times are UTC seconds and `off` is minutes ahead of UTC. `pts` is
/// [seconds, lat, lon...] and `catches` [who, seconds...], each number the step
/// from the one before, positions in 1e-5 degrees.
Map<String, Object?>? reviewData({
  required TripData open,
  required List<TripData> group,
  required List<Trip> all,
  required List<String> names,
  required HomeSetting? home,
  List<ReviewPhoto> photos = const [],
  DateTime? now,
}) {
  final sessions = [for (final d in group) if (d.points.length > 1) d];
  final cur = sessions.indexWhere((d) => d.trip.id == open.trip.id);
  if (cur < 0) return null;
  final fish = <String, int>{};
  for (final d in sessions) {
    for (final c in d.catches) {
      fish[c.angler] = (fish[c.angler] ?? 0) + 1;
    }
  }
  final (two, left) = reviewAnglers(names, fish);
  final year = open.trip.stats.start.year;
  final homeAt = home != null && home.set ? (home.lat, home.lon) : null;
  final sorted = [...photos]..sort((a, b) => a.takenMs.compareTo(b.takenMs));
  final trips = [for (final d in sessions) d.trip];
  final out = <Map<String, Object?>>[];
  for (final d in sessions) {
    out.add(_session(d, two, [for (final p in sorted) if (identical(sessionFor(p.takenMs, trips), d.trip)) p]));
  }
  return {
    'anglers': two,
    'left': [for (final (n, f) in left) [n, f]],
    'cur': cur,
    'year': year,
    'now': (now ?? DateTime.now()).year,
    'sessions': out,
    'season': [
      for (final t in [...all]..sort((a, b) => a.stats.startMs.compareTo(b.stats.startMs)))
        if (t.stats.start.year == year)
          {
            'start': t.stats.startMs ~/ 1000,
            'off': _offset(t.stats.start),
            'sc': [for (final n in two) t.stats.catchesByAngler[n] ?? 0],
            'lat': _centre(t)?.$1,
            'lon': _centre(t)?.$2,
            'home': _within(_centre(t), homeAt, 5),
          },
    ],
  };
}

int _offset(DateTime t) => t.timeZoneOffset.inMinutes;

Map<String, Object?> _session(TripData d, List<String> two, List<ReviewPhoto> photos) {
  final thin = thinTrack(d.points);
  final start = thin.first.time.millisecondsSinceEpoch ~/ 1000;
  int since(int ms) => ms ~/ 1000 - start;
  final pts = <int>[];
  var t = 0, la = 0, lo = 0;
  for (final p in thin) {
    final pt = since(p.time.millisecondsSinceEpoch), pa = (p.lat * 1e5).round(), po = (p.lon * 1e5).round();
    pts.addAll([pt - t, pa - la, po - lo]);
    (t, la, lo) = (pt, pa, po);
  }
  final catches = <int>[];
  var at = 0;
  for (final c in d.catches) {
    final who = two.indexOf(c.angler);
    if (who < 0 || c.event.t == null) continue;
    final s = math.max(0, since(c.event.t!));
    catches.addAll([who, s - at]);
    at = s;
  }
  return {
    'start': start,
    'off': _offset(d.trip.stats.at(thin.first.time.millisecondsSinceEpoch)),
    'pts': pts,
    'catches': catches,
    'km': double.parse((d.trip.stats.distanceM / 1000).toStringAsFixed(2)),
    'water': d.trip.stats.waterS,
    'photos': [for (final p in photos) [since(p.takenMs), p.url]],
  };
}

/// The whole page: the asset with its three marks filled in.
String reviewPage(String asset, {required String ground, required List<int> font, required Object? data}) => asset
    .replaceFirst('@@FONT@@', base64Encode(font))
    .replaceFirst('@@GROUND@@', ground)
    // '<' can't end the script early, whatever an angler is called
    .replaceFirst('@@DATA@@', jsonEncode(data).replaceAll('<', r'\u003c'));

/// When a photo file was taken: from a camera's file name (20230224_065417.jpg),
/// else the date the camera wrote inside it (EXIF). Both are the clock where it
/// was taken, so they're read as the time at [place], where the session was.
/// A Pixel's names (PXL_...) are in UTC.
/// Null if neither says. The photo's own location is never used.
DateTime? photoTaken(String name, List<int> bytes, {(double, double)? place}) =>
    _date(RegExp(r'(?:^|\D)(20\d\d)(\d\d)(\d\d)[_-](\d\d)(\d\d)(\d\d)').firstMatch(name), place, utc: name.startsWith('PXL_')) ??
    _exifTaken(bytes, place);

DateTime? _date(RegExpMatch? m, (double, double)? place, {bool utc = false}) {
  if (m == null) return null;
  final v = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
  final d = utc
      ? DateTime.utc(v[0], v[1], v[2], v[3], v[4], v[5])
      : fromPlaceClock(place?.$1, place?.$2, v[0], v[1], v[2], v[3], v[4], v[5]);
  return d.month == v[1] && d.day == v[2] && v[3] < 24 && v[4] < 60 && v[5] < 60 ? d : null;
}

/// DateTimeOriginal (tag 0x9003) from a JPEG's EXIF block.
DateTime? _exifTaken(List<int> b, (double, double)? place) {
  const mark = [0x45, 0x78, 0x69, 0x66, 0, 0]; // "Exif", then the TIFF header
  final end = b.length < 1 << 17 ? b.length : 1 << 17;
  var o = -1;
  for (var i = 0; i + 14 < end && o < 0; i++) {
    if (Iterable<int>.generate(6).every((k) => b[i + k] == mark[k])) o = i + 6;
  }
  if (o < 0) return null;
  final little = b[o] == 0x49;
  int read(int at, int n) {
    if (at < 0 || at + n > b.length) throw const FormatException();
    var v = 0;
    for (var k = 0; k < n; k++) {
      v = (v << 8) | b[at + (little ? n - 1 - k : k)];
    }
    return v;
  }

  int? entry(int ifd, int tag) {
    final n = read(o + ifd, 2);
    for (var k = 0; k < n; k++) {
      final e = o + ifd + 2 + k * 12;
      if (read(e, 2) == tag) return read(e + 8, 4);
    }
    return null;
  }

  try {
    final sub = entry(read(o + 4, 4), 0x8769);
    final at = sub == null ? null : entry(sub, 0x9003);
    if (at == null || o + at + 19 > b.length) return null;
    final text = String.fromCharCodes(b.sublist(o + at, o + at + 19));
    return _date(RegExp(r'^(\d{4}):(\d\d):(\d\d) (\d\d):(\d\d):(\d\d)$').firstMatch(text), place);
  } on FormatException {
    return null;
  }
}
