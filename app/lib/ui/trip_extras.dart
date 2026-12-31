
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart' show Permission, PermissionActions;
import 'package:photo_manager/photo_manager.dart';

import '../core/conditions.dart';
import '../core/photo_match.dart';
import '../core/place_time.dart';
import '../data/repository.dart';
import '../data/session_photos.dart';
import '../data/tv_review.dart';
import '../main.dart';
import 'format.dart';

// ---- Photos ----

enum PhotoAccess { notAsked, granted, limited, denied }

class TripPhotos {
  const TripPhotos(this.access, this.byCatch, this.unmatched, [this.atMs = const {}, this.none]);
  final PhotoAccess access;
  final Map<int, List<AssetEntity>> byCatch;
  final List<AssetEntity> unmatched;

  /// Photo id -> when in the trip the replay shows it (photoMoment).
  final Map<String, int> atMs;

  /// Why there are none, if there are none (whyNoPhotos).
  final String? none;

  int get total => byCatch.values.fold(0, (a, l) => a + l.length) + unmatched.length;
}

/// A gallery photo and when in its session to show it.
class SessionPhoto {
  const SessionPhoto(this.asset, this.atMs);
  final AssetEntity asset;
  final int atMs;
}

/// Finds gallery photos taken during a trip and puts each on the nearest catch.
/// Photos never leave the phone; only their times and places are read.
class PhotoService {
  static const _option = PermissionRequestOption(
    androidPermission: AndroidPermission(type: RequestType.image, mediaLocation: false),
  );

  static PhotoAccess _map(PermissionState s) => switch (s) {
        PermissionState.authorized => PhotoAccess.granted,
        PermissionState.limited => PhotoAccess.limited,
        PermissionState.notDetermined => PhotoAccess.notAsked,
        _ => PhotoAccess.denied,
      };

  static Future<PhotoAccess> current() async => _map(await PhotoManager.getPermissionState(requestOption: _option));

  static Future<PhotoAccess> request() async => _map(await PhotoManager.requestPermissionExtend(requestOption: _option));

  static Future<void> openSettings() => PhotoManager.openSetting();

  /// The photos of one trip. [all] is every trip, so that a photo taken during
  /// another one the same day isn't counted here too.
  static Future<TripPhotos> forTrip(TripData d, List<Trip> all) async {
    final access = await current();
    var thatDay = 0;
    final found = await matched([d], all: all, onDates: (n) => thatDay = n);
    if (found.isEmpty) return TripPhotos(access, const {}, const [], const {}, await whyNone([d.trip], thatDay));
    final byId = {for (final p in found) p.asset.id: p};
    final m = matchPhotos(
      [for (final p in found) PhotoRef(p.asset.id, p.asset.createDateTime.millisecondsSinceEpoch)],
      [
        for (final c in d.catches)
          if (c.event.t != null) CatchRef(c.id, c.event.t!)
      ],
    );
    return TripPhotos(
      access,
      {for (final e in m.byCatch.entries) e.key: [for (final p in e.value) byId[p.id]!.asset]},
      [for (final p in m.unmatched) byId[p.id]!.asset],
      {for (final p in found) p.asset.id: p.atMs},
    );
  }

  /// The gallery's photos from these sessions, found by time or by date and
  /// place (photoMoment), in the order to show them. None without photo access.
  /// [onDates] hears how many there were on the sessions' dates, matched or not.
  static Future<List<SessionPhoto>> matched(List<TripData> sessions,
      {List<Trip> all = const [], void Function(int)? onDates}) async {
    final access = await current();
    if (access != PhotoAccess.granted && access != PhotoAccess.limited) return const [];
    // Where a photo was taken is hidden from apps without this. Android gives it
    // without asking once all photos are allowed.
    if (access == PhotoAccess.granted) {
      try {
        await Permission.accessMediaLocation.request();
      } catch (_) {
        // matched by time only
      }
    }
    final out = <String, SessionPhoto>{};
    final seen = <String>{};
    final elsewhere = <String, (AssetEntity, (double, double)?)>{};
    for (final d in sessions) {
      for (final a in await _onDate(d.trip)) {
        final taken = a.createDateTime.millisecondsSinceEpoch;
        final (from, to) = photoSpan(d.trip);
        if (taken >= from && taken < to) seen.add(a.id);
        if (out.containsKey(a.id)) continue;
        if (photoInSession(taken, d.trip)) {
          out[a.id] = SessionPhoto(a, taken);
        } else if (!all.any((t) => photoInSession(taken, t)) && !sessions.any((s) => photoInSession(taken, s.trip))) {
          elsewhere[a.id] ??= (a, await _where(a));
        }
      }
    }
    onDates?.call(seen.length);
    for (final (a, where) in elsewhere.values) {
      final taken = a.createDateTime.millisecondsSinceEpoch;
      int? best;
      for (final d in sessions) {
        final at = photoMoment(taken, d, where: where);
        if (at != null && (best == null || (at - taken).abs() < (best - taken).abs())) best = at;
      }
      if (best != null) out[a.id] = SessionPhoto(a, best);
    }
    return [...out.values]..sort((a, b) => a.atMs.compareTo(b.atMs));
  }

  /// What to say when no photo matched: [thatDay] of them were from the date.
  static Future<String> whyNone(List<Trip> trips, int thatDay) async {
    final total = await PhotoManager.getAssetCount(filterOption: CustomFilter.sql(where: 'media_type = 1'), type: RequestType.image);
    final first = await PhotoManager.getAssetListRange(
        start: 0,
        end: 1,
        filterOption: CustomFilter.sql(where: 'media_type = 1 AND datetaken > 0', orderBy: [OrderByItem.asc('datetaken')]),
        type: RequestType.image);
    return whyNoPhotos(
      thatDay: thatDay,
      total: total,
      oldest: first.isEmpty ? null : Fmt.month(first.first.createDateTime),
      oneDay: {for (final t in trips) dayOf(t.stats.start)}.length == 1,
    );
  }

  /// What to say when the search itself failed.
  static String failed(Object e) {
    final s = '$e';
    return "The search for photos didn't work. (${s.length > 160 ? s.substring(0, 160) : s})";
  }

  static Future<(double, double)?> _where(AssetEntity a) async {
    try {
      final l = await a.latlngAsync();
      return l == null ? null : (l.latitude, l.longitude);
    } catch (_) {
      return null;
    }
  }

  /// The gallery's photos from the trip's date, each with its time put right.
  static Future<List<AssetEntity>> _onDate(Trip t) async {
    final filter = CustomFilter.sql(
      where: galleryWhere(t),
      orderBy: [OrderByItem.asc('datetaken')],
    );
    final count = await PhotoManager.getAssetCount(filterOption: filter, type: RequestType.image);
    if (count == 0) return const [];
    final found = await PhotoManager.getAssetListRange(
        start: 0, end: count.clamp(1, 2000), filterOption: filter, type: RequestType.image);
    return [
      for (final a in found)
        a.copyWith(createDateSecond: galleryTakenMs(t, a.title, a.createDateTime.millisecondsSinceEpoch) ~/ 1000)
    ];
  }
}

// ---- Conditions ----

class TripConditions {
  const TripConditions({this.weather, this.marine, this.error, required this.lat, required this.lon});
  final HourlySeries? weather;
  final HourlySeries? marine;
  final String? error;
  final double lat, lon;

  CatchConditions forCatch(StoredCatch c) => conditionsAt(
        time: c.time!,
        lat: c.event.lat ?? lat,
        lon: c.event.lon ?? lon,
        weather: weather,
        marine: marine,
      );
}

/// Where to ask Open-Meteo about: the middle of the catches, or of the route.
(double, double)? _tripCentre(TripData d) {
  final withPos = d.catches.where((c) => c.event.hasPosition).toList();
  if (withPos.isNotEmpty) {
    final lat = withPos.map((c) => c.event.lat!).reduce((a, b) => a + b) / withPos.length;
    final lon = withPos.map((c) => c.event.lon!).reduce((a, b) => a + b) / withPos.length;
    return (lat, lon);
  }
  final b = d.trip.stats.bounds;
  return b == null ? null : (b.centerLat, b.centerLon);
}

/// Conditions for a trip: from the cache if we have them, else from Open-Meteo.
Future<TripConditions?> loadConditions(AppServices s, TripData d, {bool refresh = false}) async {
  final centre = _tripCentre(d);
  if (centre == null) return null;
  final (lat, lon) = centre;
  final cached = await s.repo.cachedConditions(d.trip.id);
  // Until 2027-01-01 the cloud wasn't asked for, so those get asked for again.
  final had = cached?['weather'] as String?;
  final stale = cached == null ||
      had != null && !had.contains('cloud_cover_low') ||
      had == null && DateTime.now().millisecondsSinceEpoch - (cached['fetched_at'] as int) > 3600000;
  if (cached != null && !refresh && !stale) {
    return TripConditions(
      weather: HourlySeries.fromJson(cached['weather'] as String?),
      marine: HourlySeries.fromJson(cached['marine'] as String?),
      lat: lat,
      lon: lon,
    );
  }
  final r = await fetchConditions(s.httpClient,
      lat: lat, lon: lon, start: d.trip.stats.start, end: d.trip.stats.end);
  // With no signal, what we had is still good.
  final weather = r.weather ?? had, marine = r.marine ?? cached?['marine'] as String?;
  if (r.weather != null || r.marine != null) {
    await s.repo.saveConditions(d.trip.id, lat, lon, weather, marine);
  }
  return TripConditions(
    weather: HourlySeries.fromJson(weather),
    marine: HourlySeries.fromJson(marine),
    error: weather == null && marine == null ? r.error : null,
    lat: lat,
    lon: lon,
  );
}

/// A trip photo shown over the map during the replay, like a print laid on
/// the chart, with the time it was taken.
class ReplayPhoto extends StatelessWidget {
  const ReplayPhoto({super.key, required this.asset, required this.at, required this.image, this.bottom = 0.3});

  /// The trip's clock (TripStats.at).
  final DateTime Function(int ms) at;
  final AssetEntity asset;

  /// The picture, already loaded, so it's there the moment the boat stops for it.
  final ImageProvider image;

  /// Part of the screen's height covered at the bottom (the sheet).
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final t = at(asset.createDateTime.millisecondsSinceEpoch);
    final hh = t.hour % 12 == 0 ? 12 : t.hour % 12, mm = t.minute.toString().padLeft(2, '0');
    return Padding(
      padding: EdgeInsets.fromLTRB(28, 120, 28, size.height * bottom + 16),
      child: Center(
        child: Transform.rotate(
          angle: (asset.id.hashCode.isEven ? 1 : -1) * 0.03,
          child: Container(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
            decoration: BoxDecoration(
              color: const Color(0xFFF8F4E3),
              boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 18, offset: Offset(0, 6))],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: Image(image: image, fit: BoxFit.contain, gaplessPlayback: true)),
                const SizedBox(height: 4),
                Text('$hh:$mm ${t.hour >= 12 ? 'pm' : 'am'}',
                    style: const TextStyle(color: Color(0xFF14191D), fontWeight: FontWeight.w600, fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
