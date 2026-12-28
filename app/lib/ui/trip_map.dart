import 'dart:async';
import 'dart:math' as math;
import 'dart:math' show Point;

import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../core/drifts.dart';
import '../core/geo.dart';
import '../core/log_csv.dart';
import '../core/trips.dart';
import '../data/repository.dart';
import 'theme.dart';

/// OpenFreeMap's Liberty style: free vector tiles with no API key. Blue
/// water, light land and shaded relief, readable in sunlight on a boat. It's
/// used in dark mode too: the dark style's near-black water and land were
/// hard to make out outdoors.
const _mapStyle = 'https://tiles.openfreemap.org/styles/liberty';

/// The dark outline under the route and around the pins, so the speed
/// colours stand out on blue water and light land alike.
const _outline = '#0f172a';

/// Dots: about 7 px across, 23 to 45 px apart on screen (as the TV review).
const double _dotPx = 7;

/// The trip map: speed-shaded route, start and end, catch pins per angler,
/// and the boat marker and reveal filters the replay drives.
class TripMap extends StatefulWidget {
  const TripMap({
    super.key,
    required this.data,
    required this.bottomPadding,
    this.onCatchTap,
  });

  final TripData data;

  /// Space covered by the bottom sheet, so the route fits above it.
  final double bottomPadding;
  final void Function(StoredCatch c)? onCatchTap;

  @override
  State<TripMap> createState() => TripMapState();
}

class TripMapState extends State<TripMap> {
  MapLibreMapController? _map;
  bool _styleReady = false;
  // Replay time wanted and last applied to the map; -1 means the whole trip.
  static const _whole = -1;
  int _want = _whole;
  int _have = _whole;
  bool _updating = false;

  static const _always = ['>=', ['get', 't'], 0];

  // The track (Jason, 2026-12-28): a line for each drift, dots for everything
  // else (motoring, the ramp). Same drift rule and look as the replay page and
  // the TV review. Speed colours stay on both.
  late final List<Drift> _drifts = findDrifts(
      widget.data.track, [for (final c in widget.data.catches) if (c.event.t != null) c.event.t!]);
  late final List<bool> _inDrift = () {
    final l = List.filled(widget.data.track.length, false);
    for (final d in _drifts) {
      for (var i = d.i0 + 1; i <= d.i1; i++) {
        l[i] = true;
      }
    }
    return l;
  }();
  static const _drift = ['==', ['get', 'drift'], true];
  Object? _speedColor;

  // Dots off the drifts, every 8 m or more from the last one, each with its
  // level: how many times its number along the stretch halves evenly. Zooming
  // out drops the lower levels, so the gap stays 23 to 45 px on screen and a
  // dot never moves (as dots() on the page and TV review).
  Map<String, dynamic> _dotsGeoJson() {
    final pts = widget.data.track, feats = <Map<String, dynamic>>[];
    for (final (i, lv) in trackDots(pts, _inDrift, gapMs: segmentGap.inMilliseconds)) {
      final p = pts[i];
      feats.add({
        'type': 'Feature',
        'properties': {'t': p.t, 'speed': p.speedKmh ?? 0, 'lv': lv},
        'geometry': {
          'type': 'Point',
          'coordinates': [p.lon, p.lat]
        },
      });
    }
    return {'type': 'FeatureCollection', 'features': feats};
  }

  /// The zoom range for each level: level l is the lowest shown in [lo, hi).
  List<(double, double)> _dotBands() {
    final pts = widget.data.track;
    final lat = pts.isEmpty ? 0.0 : pts.first.lat;
    final mPerPx0 = 40075016 * math.cos(lat * math.pi / 180) / 512; // at zoom 0
    // at zoom z, level l dots are 8·2^l m apart; that's 23 px at z = log2(23·m0 / (8·2^l))
    final z0 = math.log(23 * mPerPx0 / dotStepM) / math.ln2;
    return [for (var l = 0; l <= dotMaxLevel; l++) (z0 - l, z0 - l + 1)];
  }

  // During a replay: dots still to come are faint grey; outside one, all show.
  Future<void> _dotsAt(int? t) async {
    final m = _map;
    if (m == null) return;
    final props = t == null
        ? CircleLayerProperties(circleColor: _speedColor, circleOpacity: 1.0, circleStrokeOpacity: 1.0)
        : CircleLayerProperties(
            circleColor: ['case', ['<=', ['get', 't'], t], _speedColor, '#64748b'],
            circleOpacity: ['case', ['<=', ['get', 't'], t], 1.0, 0.45],
            circleStrokeOpacity: ['case', ['<=', ['get', 't'], t], 1.0, 0.3]);
    for (var l = 0; l < _dotBands().length; l++) {
      await m.setLayerProperties('dots-$l', props);
    }
  }
  static List<Object> _and(List<Object> a, List<Object> b) => ['all', a, b];

  @override
  void dispose() {
    _map?.onFeatureTapped.clear();
    super.dispose();
  }

  // ---- GeoJSON ----

  Map<String, dynamic> _routeGeoJson() {
    final features = <Map<String, dynamic>>[];
    final index = {for (var i = 0; i < widget.data.track.length; i++) widget.data.track[i]: i};
    bool inDrift(TrackPoint p) => _inDrift[index[p] ?? 0];
    for (final seg in splitSegments(widget.data.track)) {
      // Runs of up to 8 legs with similar speed share one feature, which keeps
      // the feature count down while the replay can still reveal them smoothly.
      var run = <TrackPoint>[];
      int? bucket;
      bool? drift;
      void flush() {
        if (run.length < 2) return;
        final speeds = [for (final p in run) p.speedKmh ?? 0];
        final avg = speeds.reduce((a, b) => a + b) / speeds.length;
        features.add({
          'type': 'Feature',
          'properties': {'speed': avg, 't': run.last.t, 'drift': inDrift(run.last)},
          'geometry': {
            'type': 'LineString',
            'coordinates': [for (final p in run) [p.lon, p.lat]],
          },
        });
      }

      for (final p in seg) {
        final b = ((p.speedKmh ?? 0) / 3).floor();
        final dr = inDrift(p);
        if (run.isNotEmpty && (b != bucket || dr != drift || run.length >= 8)) {
          final last = run.last;
          flush();
          run = [last];
        }
        bucket = b;
        drift = dr;
        run.add(p);
      }
      flush();
    }
    return {'type': 'FeatureCollection', 'features': features};
  }

  Map<String, dynamic> _catchesGeoJson() => {
        'type': 'FeatureCollection',
        'features': [
          for (final c in widget.data.catches)
            if (c.event.hasPosition)
              {
                'type': 'Feature',
                'id': c.id,
                'properties': {
                  'id': c.id,
                  'angler': c.angler,
                  'color': colorHex(anglerColor(c.angler)),
                  't': c.event.t ?? 0,
                },
                'geometry': {
                  'type': 'Point',
                  'coordinates': [c.event.lon, c.event.lat],
                },
              }
        ],
      };

  Map<String, dynamic> _endsGeoJson() {
    final pts = widget.data.track;
    if (pts.isEmpty) return const {'type': 'FeatureCollection', 'features': []};
    Map<String, dynamic> f(TrackPoint p, String kind) => {
          'type': 'Feature',
          'properties': {'kind': kind},
          'geometry': {
            'type': 'Point',
            'coordinates': [p.lon, p.lat]
          },
        };
    return {
      'type': 'FeatureCollection',
      'features': [f(pts.first, 'start'), f(pts.last, 'end')],
    };
  }

  static Map<String, dynamic> _point(double lat, double lon) => {
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'properties': <String, dynamic>{},
            'geometry': {
              'type': 'Point',
              'coordinates': [lon, lat]
            },
          }
        ],
      };

  static const _empty = {'type': 'FeatureCollection', 'features': <dynamic>[]};

  // ---- Map setup ----

  LatLngBounds? _bounds() {
    final b = widget.data.trip.stats.bounds ??
        GeoBounds.of([for (final p in widget.data.track) (p.lat, p.lon)]);
    if (b == null) return null;
    // Pad a single-point trip so the camera has something to fit.
    const e = 0.002;
    return LatLngBounds(
      southwest: LatLng(b.minLat - (b.maxLat == b.minLat ? e : 0), b.minLon - (b.maxLon == b.minLon ? e : 0)),
      northeast: LatLng(b.maxLat + (b.maxLat == b.minLat ? e : 0), b.maxLon + (b.maxLon == b.minLon ? e : 0)),
    );
  }

  void fitRoute({bool animate = true}) {
    _shown = null;
    final m = _map, b = _bounds();
    if (m == null || b == null) return;
    final u = CameraUpdate.newLatLngBounds(b, left: 48, right: 48, top: 110, bottom: widget.bottomPadding + 32);
    animate ? m.animateCamera(u, duration: const Duration(milliseconds: 700)) : m.moveCamera(u);
  }

  Future<void> _onStyleLoaded() async {
    final m = _map;
    if (m == null) return;
    await m.addGeoJsonSource('route', _routeGeoJson());
    await m.addGeoJsonSource('ends', _endsGeoJson());
    await m.addGeoJsonSource('catches', _catchesGeoJson());
    await m.addGeoJsonSource('boat', _empty);

    final speedColor = [
      'interpolate',
      ['linear'],
      ['get', 'speed'],
      for (final (kmh, c) in speedRamp) ...[kmh, colorHex(c)],
    ];

    // The whole route, faded, shown under the revealed part during a replay.
    await m.addLineLayer(
        'route',
        'route-ghost',
        const LineLayerProperties(
          lineColor: '#64748b',
          lineWidth: 3.0,
          lineOpacity: 0.0,
          lineJoin: 'round',
          lineCap: 'round',
        ),
        filter: _drift,
        enableInteraction: false);
    await m.addLineLayer(
        'route',
        'route-casing',
        const LineLayerProperties(
            lineColor: _outline, lineWidth: 7.5, lineOpacity: 0.85, lineJoin: 'round', lineCap: 'round'),
        filter: _drift,
        enableInteraction: false);
    await m.addLineLayer(
        'route',
        'route-line',
        LineLayerProperties(lineColor: speedColor, lineWidth: 4.5, lineJoin: 'round', lineCap: 'round'),
        filter: _drift,
        enableInteraction: false);
    // Dots: one circle layer per zoom band. Each band shows the dots whose
    // level is high enough that they sit 23 to 45 px apart at that zoom.
    await m.addGeoJsonSource('dots', _dotsGeoJson());
    final b = _dotBands();
    for (var l = 0; l < b.length; l++) {
      await m.addCircleLayer(
          'dots',
          'dots-$l',
          CircleLayerProperties(
            circleRadius: _dotPx / 2,
            circleColor: speedColor,
            circleStrokeColor: _outline,
            circleStrokeWidth: 1.5,
          ),
          minzoom: l == b.length - 1 ? null : math.max(0.0, b[l].$1),
          maxzoom: l == 0 ? null : b[l].$2,
          filter: ['>=', ['get', 'lv'], l],
          enableInteraction: false);
    }
    _speedColor = speedColor;
    await m.addCircleLayer(
        'ends',
        'ends',
        CircleLayerProperties(
          circleRadius: 6.0,
          circleColor: ['match', ['get', 'kind'], 'start', '#16a34a', '#dc2626'],
          circleStrokeColor: '#ffffff',
          circleStrokeWidth: 2.5,
        ),
        enableInteraction: false);
    await m.addCircleLayer(
        'catches',
        'catch-halo',
        const CircleLayerProperties(circleRadius: 12.0, circleColor: _outline, circleOpacity: 0.8),
        filter: _always,
        enableInteraction: false);
    await m.addCircleLayer(
        'catches',
        'catch-pin',
        CircleLayerProperties(
          circleRadius: 8.5,
          circleColor: ['get', 'color'],
          circleStrokeColor: '#ffffff',
          circleStrokeWidth: 2.5,
        ),
        filter: _always);
    await m.addCircleLayer(
        'boat',
        'boat-halo',
        CircleLayerProperties(circleRadius: 15.0, circleColor: colorHex(seedColor), circleOpacity: 0.25),
        enableInteraction: false);
    await m.addCircleLayer(
        'boat',
        'boat',
        const CircleLayerProperties(
          circleRadius: 7.0,
          circleColor: '#ffffff',
          circleStrokeColor: '#0e6e78',
          circleStrokeWidth: 3.5,
        ),
        enableInteraction: false);

    m.onFeatureTapped.add((_, _, id, layerId, _) {
      if (layerId != 'catch-pin') return;
      final cid = int.tryParse(id);
      for (final c in widget.data.catches) {
        if (c.id == cid) {
          widget.onCatchTap?.call(c);
          return;
        }
      }
    });

    _styleReady = true;
    fitRoute(animate: false);
    if (_want != _have) unawaited(_apply());
  }

  // ---- Replay ----

  /// Shows the trip up to [t] (ms), or the whole trip when null. [speed] is
  /// the replay's speed (trip time per screen time), for the camera's hold.
  void setReplayTime(int? t, {int speed = 60}) {
    _want = t ?? _whole;
    if (t != null) {
      _follow(t, speed);
    } else if (_shown != null) {
      fitRoute();
    }
    if (_styleReady && !_updating) unawaited(_apply());
  }

  // ---- Camera: close in on each drift, back out while motoring ----
  // Shared with the replay page and TV review: a drift fills the view with
  // about 100 m round it (160 m across at least); a run between drifts shows
  // the run and the next drift together; a view stays up at least 4 s on
  // screen, so a short run slides straight on to the next drift; moves take
  // 1.6 s.

  List<(int, LatLngBounds)>? _views;
  int _viewSpeed = 0;
  LatLngBounds? _shown;

  LatLngBounds _box(int i0, int i1, double marginM) {
    final pts = widget.data.track;
    var a = 90.0, b = -90.0, c = 180.0, d = -180.0;
    for (var i = i0; i <= i1; i++) {
      final p = pts[i];
      a = math.min(a, p.lat);
      b = math.max(b, p.lat);
      c = math.min(c, p.lon);
      d = math.max(d, p.lon);
    }
    final mLat = 111320.0, mLon = 111320.0 * math.cos((a + b) / 2 * math.pi / 180);
    var dLat = marginM / mLat, dLon = marginM / mLon;
    // at least 160 m across
    dLat = math.max(dLat, (160 / mLat - (b - a)) / 2);
    dLon = math.max(dLon, (160 / mLon - (d - c)) / 2);
    return LatLngBounds(southwest: LatLng(a - dLat, c - dLon), northeast: LatLng(b + dLat, d + dLon));
  }

  List<(int, LatLngBounds)> _makeViews(int speed) {
    final pts = widget.data.track, ds = _drifts, last = pts.length - 1;
    if (pts.length < 2) return const [];
    if (ds.isEmpty) return [(pts.first.t, _box(0, last, 60))];
    final v = <(int, LatLngBounds, bool)>[(pts.first.t, _box(0, ds.first.i1, 60), true)];
    for (var k = 0; k < ds.length; k++) {
      final d = ds[k];
      v.add((d.startMs, _box(d.i0, d.i1, 100), false));
      v.add((d.endMs, k + 1 < ds.length ? _box(d.i1, ds[k + 1].i1, 60) : _box(d.i0, last, 60), true));
    }
    final hold = 4000 * speed;
    final out = <(int, LatLngBounds)>[];
    for (var i = 0; i < v.length; i++) {
      final end = i + 1 < v.length ? v[i + 1].$1 : pts.last.t;
      if (v[i].$3 && i > 0 && end - v[i].$1 < hold) continue;
      var t = v[i].$1;
      if (out.isNotEmpty) t = math.max(t, out.last.$1 + hold);
      out.add((t, v[i].$2));
    }
    return out;
  }

  void _follow(int t, int speed) {
    final m = _map;
    if (m == null || !_styleReady) return;
    if (_views == null || _viewSpeed != speed) {
      _views = _makeViews(speed);
      _viewSpeed = speed;
    }
    final vs = _views!;
    if (vs.isEmpty) return;
    var b = vs.first.$2;
    for (final v in vs) {
      if (v.$1 <= t) b = v.$2;
    }
    if (identical(b, _shown)) return;
    _shown = b;
    unawaited(m.animateCamera(
        CameraUpdate.newLatLngBounds(b, left: 40, right: 40, top: 110, bottom: widget.bottomPadding + 24),
        duration: const Duration(milliseconds: 1600)));
  }

  Future<void> _apply() async {
    final m = _map;
    if (m == null) return;
    _updating = true;
    try {
      // Platform calls are async; coalesce to the latest time while one runs.
      while (_have != _want) {
        final t = _want;
        final starting = _have == _whole;
        _have = t;
        if (t == _whole) {
          await m.setLayerFilter('route-line', _drift);
          await m.setLayerFilter('route-casing', _drift);
          await _dotsAt(null);
          await m.setLayerFilter('catch-pin', _always);
          await m.setLayerFilter('catch-halo', _always);
          await m.setLayerProperties('route-ghost', const LineLayerProperties(lineOpacity: 0.0));
          await m.setGeoJsonSource('boat', _empty);
        } else {
          final shown = ['<=', ['get', 't'], t];
          if (starting) {
            await m.setLayerProperties('route-ghost', const LineLayerProperties(lineOpacity: 0.45));
          }
          await m.setLayerFilter('route-line', _and(_drift, shown));
          await m.setLayerFilter('route-casing', _and(_drift, shown));
          await _dotsAt(t);
          await m.setLayerFilter('catch-pin', shown);
          await m.setLayerFilter('catch-halo', shown);
          final pos = positionAt(widget.data.track, t);
          if (pos != null) await m.setGeoJsonSource('boat', _point(pos.$1, pos.$2));
        }
      }
    } catch (_) {
      // The style can reload under us (theme change); it re-applies when ready.
    } finally {
      _updating = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.data.trip.stats.bounds;
    return MapLibreMap(
      styleString: _mapStyle,
      initialCameraPosition: CameraPosition(
        target: b == null ? const LatLng(-33.85, 151.25) : LatLng(b.centerLat, b.centerLon),
        zoom: 12,
      ),
      onMapCreated: (c) => _map = c,
      onStyleLoadedCallback: () {
        _styleReady = false;
        _have = _whole; // a fresh style shows the whole trip
        _onStyleLoaded();
      },
      compassEnabled: true,
      compassViewPosition: CompassViewPosition.topRight,
      compassViewMargins: const Point(16, 120),
      rotateGesturesEnabled: true,
      tiltGesturesEnabled: false,
      attributionButtonPosition: AttributionButtonPosition.bottomRight,
      attributionButtonMargins: Point(8, widget.bottomPadding + 8),
    );
  }
}
