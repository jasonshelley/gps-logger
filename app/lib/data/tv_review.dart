import 'dart:convert';
import 'dart:math' as math;

import '../core/commentary.dart';
import '../core/drifts.dart';
import '../core/geo.dart';
import '../core/place_time.dart';
import '../core/replay_link.dart';
import '../core/stops.dart';
import '../core/ways.dart';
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

/// The page's data (assets/review/index.html, "the data"), or null when the
/// opened session has no track to show:
///
///     {anglers: [a, b], left: [[name, fish]...], cur, year, now,
///      sessions: [{start, off, pts, catches, km, water, photos,
///        by, drifts, lines, past}...],
///      season: [{start, off, sc: [a, b], lat, lon, home}...]}
///
/// Times are UTC seconds and `off` is minutes ahead of UTC. `pts` is
/// [seconds, lat, lon...] and `catches` [who, seconds...], each number the step
/// from the one before, positions in 1e-5 degrees. `by` is
/// [[seconds, 0 boat, 1 car or 2 on foot]...], from then on. `drifts` is
/// [[from, to]...] in seconds, worked out here from every logged point, so the
/// TV and the trip map end each drift at the same place. `lines` is what the
/// commentator says, [[seconds, text, Say, fish before it, [lat, lon, m]?]...],
/// and `past` the earlier fish for his last lines, [[lat, lon, who]...].
Map<String, Object?>? reviewData({
  required TripData open,
  required List<TripData> group,
  required List<Trip> all,
  required List<String> names,
  required HomeSetting? home,
  List<ReviewPhoto> photos = const [],
  Map<int, List<Way>> ways = const {}, // by trip
  Map<int, Talk> talk = const {}, // by trip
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
  final unplaced = [...photos]..sort((a, b) => a.takenMs.compareTo(b.takenMs));
  final out = <Map<String, Object?>>[];
  for (final d in sessions) {
    final mine = [for (final p in unplaced) if (photoInSession(p.takenMs, d.trip)) p];
    unplaced.removeWhere(mine.contains);
    out.add(_session(d, two, mine, ways[d.trip.id] ?? const [], talk[d.trip.id]));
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

/// What the commentator says over a session, and the fish before it that he may show.
class Talk {
  const Talk(this.lines, this.past);
  final List<Line> lines;
  final List<Fish> past;
}

/// Sessions this close have the same water to compare.
const double _samePlaceKm = 8;

/// The sessions before [t] at the same place, oldest first: the commentator's history.
List<Trip> tripsBefore(List<Trip> all, Trip t) => [
      for (final o in [...all]..sort((a, b) => a.stats.startMs.compareTo(b.stats.startMs)))
        if (o.id != t.id && o.stats.endMs <= t.stats.startMs && _within(_centre(o), _centre(t), _samePlaceKm)) o
    ];

/// [d] as the commentator needs it. Only the two [anglers] in the review count.
Session talkSession(TripData d, List<String> anglers, List<Way> ways, {Wind? Function(int ms)? wind}) {
  final catches = [for (final c in d.catches) if (c.event.t != null && anglers.contains(c.angler)) (c.event.t!, c.angler)];
  int? launch;
  for (final w in ways) {
    if (w.by == By.boat) {
      launch = w.t;
      break;
    }
  }
  return Session(
    points: d.points,
    catches: catches,
    drifts: findDrifts(d.points, [for (final c in d.catches) if (c.event.t != null) c.event.t!], ways: ways),
    at: d.trip.stats.at,
    launchMs: launch?.clamp(d.points.first.t, d.points.last.t),
    wind: wind,
  );
}

/// The name of the place nearest [lat], [lon] in [ground] (ground.json), if there's one within 8 km.
String? placeNear(Object? ground, double lat, double lon) {
  final l = ground is Map ? ground['places'] : null;
  String? name;
  var best = _samePlaceKm * 1000;
  for (final p in l is List ? l : const []) {
    final m = haversineM(lat, lon, (p[2] as num).toDouble(), (p[1] as num).toDouble());
    if (m < best) (name, best) = (p[0] as String, m);
  }
  return name;
}

int _offset(DateTime t) => t.timeZoneOffset.inMinutes;

Map<String, Object?> _session(TripData d, List<String> two, List<ReviewPhoto> photos, List<Way> ways, Talk? talk) {
  final drifts = findDrifts(d.points, [for (final c in d.catches) if (c.event.t != null) c.event.t!], ways: ways);
  final thin = thinTrack(settle(d.points, ways, drifts), ways: ways, times: [for (final f in drifts) ...[f.startMs, f.endMs]]);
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
    'by': [for (final w in ways) [math.max(0, since(w.t)), w.by.index]],
    'drifts': [for (final f in drifts) [since(f.startMs), since(f.endMs)]],
    if (talk != null && talk.lines.isNotEmpty) ...{
      'lines': [
        for (final l in talk.lines)
          [since(l.ms), l.text, l.say.index, l.after, if (l.ring case final r?) [r.lat, r.lon, r.m]]
      ],
      'past': [for (final f in talk.past) [f.lat, f.lon, two.indexOf(f.who)]],
    },
  };
}

/// The whole page: the asset with its five marks filled in. [tiles] is where
/// the satellite pictures come from; without it the page draws the map. [beds]
/// is beds.json, the places with a picture of the bottom.
String reviewPage(String asset, {required String ground, String beds = '[]', required List<int> font, required Object? data, Object? tiles}) => asset
    .replaceFirst('@@FONT@@', base64Encode(font))
    .replaceFirst('@@GROUND@@', ground)
    .replaceFirst('@@BEDS@@', beds)
    .replaceFirst('@@TILES@@', jsonEncode(tiles))
    // '<' can't end the script early, whatever an angler is called
    .replaceFirst('@@DATA@@', jsonEncode(data).replaceAll('<', r'\u003c'));

/// When a photo was taken, from a camera's file name (20230224_065417.jpg), which
/// is the clock where it was taken, so it's read as the time at [place], where the
/// session was. A Pixel's names (PXL_...) are in UTC. Null if the name doesn't say.
DateTime? photoTaken(String name, {(double, double)? place}) {
  final m = RegExp(r'(?:^|\D)(20\d\d)(\d\d)(\d\d)[_-](\d\d)(\d\d)(\d\d)').firstMatch(name);
  if (m == null) return null;
  final v = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
  final d = name.startsWith('PXL_')
      ? DateTime.utc(v[0], v[1], v[2], v[3], v[4], v[5])
      : fromPlaceClock(place?.$1, place?.$2, v[0], v[1], v[2], v[3], v[4], v[5]);
  return d.month == v[1] && d.day == v[2] && v[3] < 24 && v[4] < 60 && v[5] < 60 ? d : null;
}
