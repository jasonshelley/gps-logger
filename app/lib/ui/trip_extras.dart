import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../core/conditions.dart';
import '../core/photo_match.dart';
import '../data/repository.dart';
import '../data/tv_review.dart';
import '../main.dart';

// ---- Photos ----

enum PhotoAccess { notAsked, granted, limited, denied }

class TripPhotos {
  const TripPhotos(this.access, this.byCatch, this.unmatched);
  final PhotoAccess access;
  final Map<int, List<AssetEntity>> byCatch;
  final List<AssetEntity> unmatched;

  int get total => byCatch.values.fold(0, (a, l) => a + l.length) + unmatched.length;
}

/// Finds gallery photos taken during a trip and puts each on the nearest catch.
/// Photos never leave the phone; only their timestamps are read.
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

  /// Lets the person pick more photos when access is limited (Android 14+).
  static Future<void> pickMore() => PhotoManager.presentLimited(type: RequestType.image);

  static Future<TripPhotos> forTrip(TripData d) async {
    final access = await current();
    if (access != PhotoAccess.granted && access != PhotoAccess.limited) {
      return TripPhotos(access, const {}, const []);
    }
    final assets = await _taken(d.trip);
    if (assets.isEmpty) return TripPhotos(access, const {}, const []);
    final byId = {for (final a in assets) a.id: a};
    final m = matchPhotos(
      [for (final a in assets) PhotoRef(a.id, a.createDateTime.millisecondsSinceEpoch)],
      [
        for (final c in d.catches)
          if (c.event.t != null) CatchRef(c.id, c.event.t!)
      ],
    );
    return TripPhotos(
      access,
      {for (final e in m.byCatch.entries) e.key: [for (final p in e.value) byId[p.id]!]},
      [for (final p in m.unmatched) byId[p.id]!],
    );
  }

  /// Every photo taken during these sessions, for the TV review. None without photo access.
  static Future<List<AssetEntity>> during(List<Trip> trips) async {
    final access = await current();
    if (access != PhotoAccess.granted && access != PhotoAccess.limited) return const [];
    return [for (final t in trips) ...await _taken(t)];
  }

  /// Photos up to 30 minutes after the last record still belong to the trip.
  static Future<List<AssetEntity>> _taken(Trip t) async {
    final from = DateTime.fromMillisecondsSinceEpoch(t.stats.startMs).subtract(photosBefore);
    final to = DateTime.fromMillisecondsSinceEpoch(t.stats.endMs).add(photosAfter);
    final filter = FilterOptionGroup(
      createTimeCond: DateTimeCond(min: from, max: to),
      orders: [const OrderOption(type: OrderOptionType.createDate, asc: true)],
    );
    final count = await PhotoManager.getAssetCount(filterOption: filter, type: RequestType.image);
    if (count == 0) return const [];
    return PhotoManager.getAssetListRange(
        start: 0, end: count.clamp(1, 400), filterOption: filter, type: RequestType.image);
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
  final stale = cached == null ||
      cached['weather'] == null &&
          DateTime.now().millisecondsSinceEpoch - (cached['fetched_at'] as int) > 3600000;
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
  if (r.weather != null || r.marine != null) {
    await s.repo.saveConditions(d.trip.id, lat, lon, r.weather, r.marine);
  }
  return TripConditions(
    weather: HourlySeries.fromJson(r.weather),
    marine: HourlySeries.fromJson(r.marine),
    error: r.error,
    lat: lat,
    lon: lon,
  );
}

/// A trip photo shown over the map during the replay, like a print laid on
/// the chart, with the time it was taken.
class ReplayPhoto extends StatelessWidget {
  const ReplayPhoto({super.key, required this.asset, required this.at, this.bottom = 0.3});

  /// The trip's clock (TripStats.at).
  final DateTime Function(int ms) at;
  final AssetEntity asset;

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
        child: FutureBuilder<Uint8List?>(
          future: asset.thumbnailDataWithSize(const ThumbnailSize(1080, 1080)),
          builder: (context, snap) {
            final b = snap.data;
            if (b == null) return const SizedBox.shrink();
            return Transform.rotate(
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
                    Flexible(child: Image.memory(b, fit: BoxFit.contain, gaplessPlayback: true)),
                    const SizedBox(height: 4),
                    Text('$hh:$mm ${t.hour >= 12 ? 'pm' : 'am'}',
                        style: const TextStyle(color: Color(0xFF14191D), fontWeight: FontWeight.w600, fontSize: 12)),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
