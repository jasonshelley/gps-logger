import 'dart:math' as math;

import 'geo.dart';
import 'log_csv.dart';
import 'move_meter.dart';
import 'place_time.dart';

/// A gap longer than this between records starts a new trip.
const Duration tripGap = Duration(minutes: 45);

/// A gap longer than this inside a trip breaks the route line (the logger was
/// off), the same 900 s the movement rule and the GPX export use.
const Duration segmentGap = Duration(seconds: moveSegmentGapS);

/// Speed readings above this are treated as GPS glitches.
const double maxPlausibleKmh = 120.0;

class TimeWindow {
  const TimeWindow(this.startMs, this.endMs);
  final int startMs;
  final int endMs;

  Duration get duration => Duration(milliseconds: endMs - startMs);
  bool contains(int t) => t >= startMs && t <= endMs;
  @override
  String toString() => 'TimeWindow($startMs..$endMs)';
}

/// Splits sorted record times (track points and catches) into trips wherever
/// the gap between neighbours is longer than [gap].
List<TimeWindow> splitIntoTrips(List<int> sortedTimes, {Duration gap = tripGap}) {
  final out = <TimeWindow>[];
  if (sortedTimes.isEmpty) return out;
  var start = sortedTimes.first;
  var prev = start;
  for (final t in sortedTimes.skip(1)) {
    if (t - prev > gap.inMilliseconds) {
      out.add(TimeWindow(start, prev));
      start = t;
    }
    prev = t;
  }
  out.add(TimeWindow(start, prev));
  return out;
}

/// A trip boundary from the logger's events stream (docs/metrics.md, "Trips"):
/// a home being set or cleared, or a trip starting or ending at the home
/// geofence. Times are UTC milliseconds.
enum FenceKind { homeSet, homeCleared, tripStart, tripEnd }

class FenceEvent {
  const FenceEvent(this.t, this.kind);
  final int t;
  final FenceKind kind;

  /// From an events row's type and detail, or null if it isn't one.
  static FenceKind? kindOf(String type, String detail) => switch (type) {
        'home' => detail.trim() == 'none' ? FenceKind.homeCleared : FenceKind.homeSet,
        'trip_start' => FenceKind.tripStart,
        'trip_end' => FenceKind.tripEnd,
        _ => null,
      };
}

/// Home, or where the logger spent the night: trips are the time away from it.
class HomeCircle {
  const HomeCircle(this.lat, this.lon, this.radiusM);
  final double lat;
  final double lon;
  final double radiusM;

  /// From a `home` event's detail ("lat lon radius_m"), or null.
  static HomeCircle? fromHome(String detail) {
    final v = [for (final s in detail.trim().split(RegExp(r'\s+'))) double.tryParse(s)];
    return v.length >= 3 && v[0] != null && v[1] != null && v[2] != null ? HomeCircle(v[0]!, v[1]!, v[2]!) : null;
  }
}

/// A row from the events stream that says where home or the base is, or when a
/// trip started or ended: types `home`, `base`, `trip_start` and `trip_end`.
typedef HomeRow = ({int t, String type, String detail});

/// The logger's own rule (src/geofence.h): a trip starts this far past the
/// circle for this many good fixes in a row, and ends after as many back inside.
const double fenceMarginM = 100;
const int fenceFixes = 30;
const double fenceMaxHdop = 5;

/// Poor fixes count too once they're this far past the circle: no GPS wander
/// reaches that.
const double fenceFarM = 500;

/// Trips the logger made but has no `trip_start` for, found from the [points]
/// themselves (sorted by time). Without this the app would take them for time
/// at home and not show them. It happens when Start fresh archives the
/// `trip_start` of a trip under way, or when the fixes were too poor for the
/// logger to call it a trip.
///
/// Returns the missing start and end events, to go in with the logger's own.
/// [fallback] is home when no `home` row says where it is.
List<FenceEvent> missedTrips(List<TrackPoint> points, List<HomeRow> rows, {HomeCircle? fallback}) {
  final evs = List.of(rows)..sort((a, b) => a.t.compareTo(b.t));
  final out = <FenceEvent>[];
  HomeCircle? home = fallback, circle = fallback;
  var baseAway = false; // the circle is a base away from home
  var homeOn = false; // trips go by the fence
  var onTrip = false; // by the logger's events
  var missed = false; // on a trip found here
  int good = 0, far = 0, inside = 0;
  int goodSince = 0, farSince = 0, insideSince = 0;
  TrackPoint? last;
  void restart() => good = far = inside = 0;
  void apply(HomeRow e) {
    switch (e.type) {
      case 'home':
        final h = HomeCircle.fromHome(e.detail);
        home = h;
        homeOn = h != null;
        if (!baseAway) circle = h;
        if (h == null) missed = false; // the event itself ends the trip
      case 'base':
        final v = e.detail.trim().split(RegExp(r'\s+'));
        final lat = double.tryParse(v.first), lon = v.length > 1 ? double.tryParse(v[1]) : null;
        baseAway = lat != null && lon != null;
        circle = baseAway ? HomeCircle(lat!, lon!, home?.radiusM ?? 100) : home;
      case 'trip_start':
        homeOn = true;
        onTrip = true;
        missed = false; // the logger's trip carries it on
      case 'trip_end':
        homeOn = true;
        onTrip = missed = false;
        // It ended somewhere else, so the logger had a base there that this
        // phone was never told about: don't guess until it says where it is.
        final c = circle, p = last;
        if (c != null && p != null && haversineM(c.lat, c.lon, p.lat, p.lon) > c.radiusM + 1000) circle = null;
    }
    restart();
  }

  var i = 0;
  for (final p in points) {
    while (i < evs.length && evs[i].t <= p.t) {
      apply(evs[i++]);
    }
    last = p;
    final c = circle;
    if (!homeOn || onTrip || c == null) continue;
    final d = haversineM(c.lat, c.lon, p.lat, p.lon);
    final ok = (p.hdop ?? 0) <= fenceMaxHdop;
    if (missed) {
      if (d > c.radiusM) {
        inside = 0;
      } else if (ok) {
        if (inside++ == 0) insideSince = p.t;
        if (inside >= fenceFixes) {
          out.add(FenceEvent(insideSince, FenceKind.tripEnd));
          missed = false;
          restart();
        }
      }
      continue;
    }
    if (d > c.radiusM + fenceFarM) {
      if (far++ == 0) farSince = p.t;
    } else {
      far = 0;
    }
    if (ok) {
      if (d > c.radiusM + fenceMarginM) {
        if (good++ == 0) goodSince = p.t;
      } else {
        good = 0;
      }
    }
    if (good >= fenceFixes || far >= fenceFixes) {
      final since = good >= fenceFixes && far >= fenceFixes
          ? math.min(goodSince, farSince)
          : good >= fenceFixes
              ? goodSince
              : farSince;
      out.add(FenceEvent(since, FenceKind.tripStart));
      missed = true;
      restart();
    }
  }
  return out;
}

/// Splits sorted record times into trips the same way as the logger's screen:
///  - while a home is set, a trip is the time between the logger's
///    trip_start and trip_end events (left the home geofence, got back), and
///    records at home belong to no trip;
///  - with no home, wherever the gap between records is longer than [gap].
/// A trip event outside any home period means a home was set then (its own
/// event may have had no time).
List<TimeWindow> splitTripsWithFence(List<int> sortedTimes, List<FenceEvent> events,
    {Duration gap = tripGap}) {
  if (events.isEmpty) return splitIntoTrips(sortedTimes, gap: gap);
  final evs = List.of(events)..sort((a, b) => a.t.compareTo(b.t));
  const far = 1 << 62;

  // Home periods and fence trips, as half-open [start, end) spans.
  final homes = <(int, int)>[];
  final fenced = <(int, int)>[];
  int? homeSince;
  int? tripSince;
  for (final e in evs) {
    switch (e.kind) {
      case FenceKind.homeSet:
        homeSince ??= e.t;
      case FenceKind.homeCleared:
        if (tripSince != null) fenced.add((tripSince, e.t));
        tripSince = null;
        if (homeSince != null) homes.add((homeSince, e.t));
        homeSince = null;
      case FenceKind.tripStart:
        homeSince ??= e.t;
        tripSince ??= e.t;
      case FenceKind.tripEnd:
        homeSince ??= e.t;
        if (tripSince != null) fenced.add((tripSince, e.t + 1));
        tripSince = null;
    }
  }
  if (tripSince != null) fenced.add((tripSince, far));
  if (homeSince != null) homes.add((homeSince, far));

  int? spanOf(List<(int, int)> spans, int t) {
    for (var i = 0; i < spans.length; i++) {
      if (t >= spans[i].$1 && t < spans[i].$2) return i;
    }
    return null;
  }

  final out = <TimeWindow>[];
  int? start, prev;
  Object? group; // which fenced trip, or 'gap', the open window is
  void close() {
    if (start != null) out.add(TimeWindow(start!, prev!));
    start = prev = null;
    group = null;
  }

  for (final t in sortedTimes) {
    final f = spanOf(fenced, t);
    if (f != null) {
      if (group != f) {
        close();
        start = t;
        group = f;
      }
      prev = t;
      continue;
    }
    if (spanOf(homes, t) != null) {
      close(); // at home: no trip
      continue;
    }
    if (group != 'gap' || t - prev! > gap.inMilliseconds) {
      close();
      start = t;
      group = 'gap';
    }
    prev = t;
  }
  close();
  return out;
}

/// Splits a trip's points (sorted by time) into route segments at gaps longer
/// than [gap].
List<List<TrackPoint>> splitSegments(List<TrackPoint> points, {Duration gap = segmentGap}) {
  final segs = <List<TrackPoint>>[];
  List<TrackPoint>? cur;
  TrackPoint? prev;
  for (final p in points) {
    if (cur == null || prev == null || p.t - prev.t > gap.inMilliseconds) {
      cur = <TrackPoint>[];
      segs.add(cur);
    }
    cur.add(p);
    prev = p;
  }
  return segs;
}

class TripStats {
  const TripStats({
    required this.startMs,
    required this.endMs,
    required this.distanceM,
    required this.waterS,
    required this.maxSpeedKmh,
    required this.pointCount,
    required this.catchesByAngler,
    required this.bounds,
  });

  final int startMs;
  final int endMs;
  /// Distance moved, by the movement rule in docs/metrics.md: GPS jitter
  /// while the boat sits still adds nothing.
  final double distanceM;

  /// Time on the water, by the same rule: from the first move to the last in
  /// each stretch of logging, added up. The logger's trip meter counts it the
  /// same way.
  final int waterS;

  /// The fastest speed reading while moving: poor fixes and jitter at the
  /// stops don't count. Null if the boat never moved.
  final double? maxSpeedKmh;
  final int pointCount;
  final Map<String, int> catchesByAngler;
  final GeoBounds? bounds;

  Duration get duration => Duration(milliseconds: endMs - startMs);
  bool contains(int t) => t >= startMs && t <= endMs;
  int get totalCatches => catchesByAngler.values.fold(0, (a, b) => a + b);
  Duration get onWater => Duration(seconds: waterS);

  /// Any moment of the trip, on the clock where it happened. The whole trip
  /// keeps one zone, that of its middle, even if it crosses a border.
  DateTime at(int ms) => placeTime(ms, bounds?.centerLat, bounds?.centerLon);
  DateTime get start => at(startMs);
  DateTime get end => at(endMs);
}

/// Stats for one trip. [points] and [catches] must already be the trip's
/// records; points must be sorted by time.
TripStats computeTripStats(List<TrackPoint> points, List<CatchEvent> catches) {
  final meter = MoveMeter();
  for (final p in points) {
    meter.addPoint(p);
  }
  // Max speed and bounds from the points as logged. Only readings over
  // maxPlausibleKmh are skipped, as they can't be a boat.
  double? maxSpeed;
  for (final p in points) {
    final s = p.speedKmh;
    if (s != null && s > 0 && s <= maxPlausibleKmh) maxSpeed = math.max(maxSpeed ?? 0, s);
  }

  final byAngler = <String, int>{};
  for (final c in catches) {
    byAngler[c.angler] = (byAngler[c.angler] ?? 0) + 1;
  }

  final times = <int>[
    ...points.map((p) => p.t),
    ...catches.map((c) => c.t).whereType<int>(),
  ];
  final start = times.isEmpty ? 0 : times.reduce(math.min);
  final end = times.isEmpty ? 0 : times.reduce(math.max);

  final bounds = GeoBounds.of([
    ...points.map((p) => (p.lat, p.lon)),
    ...catches.where((c) => c.hasPosition).map((c) => (c.lat!, c.lon!)),
  ]);

  return TripStats(
    startMs: start,
    endMs: end,
    distanceM: meter.distanceM,
    waterS: meter.waterS,
    maxSpeedKmh: maxSpeed,
    pointCount: points.length,
    catchesByAngler: byAngler,
    bounds: bounds,
  );
}

/// Position along the route at time [t], linearly interpolated between the
/// neighbouring points. Used by the replay. Returns null for an empty route.
(double lat, double lon)? positionAt(List<TrackPoint> points, int t) {
  if (points.isEmpty) return null;
  if (t <= points.first.t) return (points.first.lat, points.first.lon);
  if (t >= points.last.t) return (points.last.lat, points.last.lon);
  var lo = 0, hi = points.length - 1;
  while (hi - lo > 1) {
    final mid = (lo + hi) >> 1;
    if (points[mid].t <= t) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  final a = points[lo], b = points[hi];
  final f = (t - a.t) / (b.t - a.t);
  return (a.lat + (b.lat - a.lat) * f, a.lon + (b.lon - a.lon) * f);
}

/// Index of the last point at or before [t] (or -1).
int lastIndexAtOrBefore(List<TrackPoint> points, int t) {
  var lo = 0, hi = points.length - 1, ans = -1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (points[mid].t <= t) {
      ans = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return ans;
}
