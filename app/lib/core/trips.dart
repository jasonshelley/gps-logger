import 'dart:math' as math;

import 'geo.dart';
import 'log_csv.dart';
import 'move_meter.dart';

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
  DateTime get start => DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true);
  DateTime get end => DateTime.fromMillisecondsSinceEpoch(endMs, isUtc: true);
}

/// Stats for one trip. [points] and [catches] must already be the trip's
/// records; points must be sorted by time.
TripStats computeTripStats(List<TrackPoint> points, List<CatchEvent> catches) {
  final meter = MoveMeter();
  for (final p in points) {
    meter.addPoint(p);
  }
  // Max speed and bounds from the route as drawn: no poor fixes, and no
  // jitter (its speed readings are pinned to 0).
  final track = displayTrack(points);
  double? maxSpeed;
  for (final p in track) {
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
    ...track.map((p) => (p.lat, p.lon)),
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
