import 'dart:async';
import 'dart:math' as math;
import 'dart:math' show Point;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../core/drifts.dart';
import '../core/geo.dart';
import '../core/log_csv.dart';
import '../core/replay_camera.dart';
import '../core/trips.dart';
import '../core/stops.dart';
import '../core/ways.dart';
import '../data/repository.dart';
import 'hotspots.dart';
import 'map_style.dart';
import 'replay_track.dart';
import 'theme.dart';
import 'vehicles.dart';

/// Deep water, for the odd moment when neither picture of the map
/// reaches a corner of the screen.
const _water = Color(0xFF16323A);

/// The trip map: speed-shaded route, start and end, catch pins per angler,
/// and the boat marker and reveal filters the replay drives.
class TripMap extends StatefulWidget {
  const TripMap({
    super.key,
    required this.data,
    required this.bottomPadding,
    this.onCatchTap,
    this.ways = const [],
    this.allTime,
  });

  final TripData data;

  /// Space covered by the bottom sheet, so the route fits above it.
  final double bottomPadding;
  final void Function(StoredCatch c)? onCatchTap;

  /// In the car, on foot or in the boat, and from when.
  final List<Way> ways;

  /// Every trip's catches, for the hotspots to add up instead of this trip's
  /// alone (Jason, 2026-12-30: "I'd also like to be able to see an all time heat
  /// map overlay"), or null.
  final List<StoredCatch>? allTime;

  @override
  State<TripMap> createState() => TripMapState();
}

class TripMapState extends State<TripMap> with SingleTickerProviderStateMixin {
  static final _outline = colorHex(kTrackOutline);
  static final _aheadColor = colorHex(kTrackAhead);

  MapLibreMapController? _map;
  bool _styleReady = false;
  // Replay time wanted and last applied to the map; -1 means the whole trip.
  static const _whole = -1;
  int _want = _whole;
  int _have = _whole;
  bool _updating = false;

  static const _always = ['>=', ['get', 't'], 0];

  // The track (Jason, 2026-12-28): a line for each drift and each stretch on
  // foot, dots for everything else (motoring, driving, the ramp). Same drift rule and look as the replay page and
  // the TV review. The dots are coloured by speed, and a drift by who caught
  // more on it.
  late List<Drift> _drifts = _findDrifts();
  List<Drift> _findDrifts() => findDrifts(
      widget.data.points, [for (final c in widget.data.catches) if (c.event.t != null) c.event.t!],
      ways: widget.ways);
  // The trip as it's drawn, without the GPS's wander where they stopped
  // (core/stops.dart). As many points as logged, so a drift's still fit.
  late TripData _data = _drawn();
  TripData _drawn() =>
      TripData(widget.data.trip, settle(widget.data.points, widget.ways, _drifts), widget.data.catches);
  late List<bool> _inDrift = _markDrifts();
  List<bool> _markDrifts() {
    final l = List.filled(_data.track.length, false);
    for (final d in _drifts) {
      for (var i = d.i0 + 1; i <= d.i1; i++) {
        l[i] = true;
      }
    }
    return l;
  }

  static const _drift = ['==', ['get', 'drift'], true];
  // The stretches on foot, and what's a line rather than dots.
  late List<List<int>> _walks = _findWalks();
  List<List<int>> _findWalks() => walkLines(_data.track, widget.ways, _inDrift, gapMs: segmentGap.inMilliseconds);
  late List<bool> _isLine = _markLines();
  List<bool> _markLines() {
    final l = [..._inDrift];
    for (final w in _walks) {
      l.fillRange(w.first + 1, w.last + 1, true);
    }
    return l;
  }

  int _driftOf(int t) => _drifts.indexWhere((d) => t > d.startMs && t <= d.endMs);

  static const _onFoot = -2; // in place of a drift's number

  LineLayerProperties _driftLine(List<Color> colours) => LineLayerProperties(
      lineColor: [
        'match',
        ['get', 'd'],
        _onFoot,
        colorHex(kWalk),
        for (final (i, c) in colours.indexed) ...[i, colorHex(c)],
        colorHex(kDriftNone),
      ],
      lineWidth: 4.5,
      lineJoin: 'round',
      lineCap: 'round');
  List<Color>? _driftShown;

  // Dots off the lines, each with its level: how many times its number along
  // the stretch halves evenly. Zooming out drops the lower levels, so the gap
  // stays 10 to 20 px on screen and a dot never moves (as dots() on the page
  // and TV review).
  late List<TrackDot> _trackDots = _findDots();
  List<TrackDot> _findDots() => _data.track.isEmpty
      ? const []
      : trackDots(_data.track, _isLine, dotStepM(_data.track.first.lat), gapMs: segmentGap.inMilliseconds);
  Map<String, dynamic> _dotsGeoJson() {
    return {
      'type': 'FeatureCollection',
      'features': [
        for (final d in _trackDots)
          {
            'type': 'Feature',
            'properties': {'t': d.t, 'speed': d.speedKmh, 'lv': d.level},
            'geometry': {
              'type': 'Point',
              'coordinates': [d.lon, d.lat]
            },
          }
      ],
    };
  }

  // The levels to show: all at zoom [kDotZoom], one less for each zoom out.
  // The map works a filter out again at each whole zoom.
  static final _dots = [
    '>=',
    ['get', 'lv'],
    ['step', ['zoom'], kDotZoom, for (var z = 1; z <= kDotZoom; z++) ...[z, kDotZoom - z]],
  ];
  static List<Object> _and(List<Object> a, List<Object> b) => ['all', a, b];

  // Where they walked or drove can come in after the map is up: the first time
  // somewhere new it's looked up on the internet. Then the lines and dots are
  // worked out again.
  @override
  void didUpdateWidget(TripMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.allTime, widget.allTime)) {
      _setHeat();
      if (_styleReady) unawaited(_showHeat());
    }
    if (identical(oldWidget.ways, widget.ways)) return;
    _drifts = _findDrifts();
    _data = _drawn();
    _inDrift = _markDrifts();
    _walks = _findWalks();
    _isLine = _markLines();
    _trackDots = _findDots();
    _track = _makeTrack();
    if (_styleReady) unawaited(_showTrack());
  }

  Future<void> _showTrack() async {
    final m = _map, ways = widget.ways;
    if (m == null) return;
    try {
      await m.setGeoJsonSource('route', _routeGeoJson());
      await m.setGeoJsonSource('dots', _dotsGeoJson());
      await m.setLayerProperties('route-line', _driftLine(_driftShown = _track.driftColors(_want == _whole ? null : _want)));
    } catch (_) {
      // the style is loading again, and puts them on itself
    }
    _waysShown = ways;
  }

  List<Way>? _waysShown; // what the track on the map was made with

  @override
  void dispose() {
    _zoom.dispose();
    _time.dispose();
    _map?.onFeatureTapped.clear();
    super.dispose();
  }

  // ---- GeoJSON ----

  Map<String, dynamic> _routeGeoJson() {
    final features = <Map<String, dynamic>>[];
    final index = {for (var i = 0; i < _data.track.length; i++) _data.track[i]: i};
    bool inDrift(TrackPoint p) => _inDrift[index[p] ?? 0];
    for (final seg in splitSegments(_data.track)) {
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
          'properties': {'speed': avg, 't': run.last.t, 'drift': inDrift(run.last), 'd': _driftOf(run.last.t)},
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
    final pts = _data.track;
    for (final w in _walks) {
      for (var i = 1; i < w.length; i++) {
        final a = pts[w[i - 1]], b = pts[w[i]];
        features.add({
          'type': 'Feature',
          'properties': {'speed': 0, 't': b.t, 'drift': true, 'd': _onFoot},
          'geometry': {
            'type': 'LineString',
            'coordinates': [[a.lon, a.lat], [b.lon, b.lat]],
          },
        });
      }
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

  // The hotspots: this trip's fish, or every trip's. In a replay the other
  // trips' are there from the start, and this one's add to them as it goes.
  late Heat _heat;
  late Map<String, dynamic> _heatGeoJson;
  void _setHeat() {
    final all = widget.allTime;
    final own = {for (final c in widget.data.catches) c.id};
    final fish = [
      for (final c in widget.data.catches)
        if (c.event.hasPosition) (c.event, c.event.t ?? 0),
      if (all != null)
        for (final c in all)
          if (!own.contains(c.id)) (c.event, 0),
    ];
    _heat = Heat(fish, all == null ? kHotTop : allTimeTop([for (final (c, _) in fish) (c.lat!, c.lon!)]));
    _heatGeoJson = {
      'type': 'FeatureCollection',
      'features': [
        for (final (c, t) in fish)
          {
            'type': 'Feature',
            'properties': {'t': t},
            'geometry': {
              'type': 'Point',
              'coordinates': [c.lon, c.lat]
            },
          }
      ],
    };
  }

  HeatmapLayerProperties _hotspots() => HeatmapLayerProperties(
      heatmapRadius: hotRadius(_data.track.isEmpty ? 0 : _data.track.first.lat),
      heatmapWeight: 1,
      heatmapIntensity: hotIntensity(_heat.top),
      heatmapColor: hotRamp(_heat.top),
      heatmapOpacity: 1);

  @override
  void initState() {
    super.initState();
    _setHeat();
  }

  Future<void> _showHeat() async {
    final m = _map;
    if (m == null) return;
    try {
      await m.setGeoJsonSource('heat', _heatGeoJson);
      await m.setLayerProperties('hotspots', _hotspots());
    } catch (_) {
      // the style is loading again, and shows them when it's ready
    }
  }

  Map<String, dynamic> _endsGeoJson() {
    final pts = _data.track;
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

  static Map<String, dynamic> _point(double lat, double lon, By by, double heading) => {
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'properties': {'by': by.name, 'heading': heading * 180 / math.pi},
            'geometry': {
              'type': 'Point',
              'coordinates': [lon, lat]
            },
          }
        ],
      };

  static const _empty = {'type': 'FeatureCollection', 'features': <dynamic>[]};

  // The track still to come. All of a layer's properties go in each time:
  // setLayerProperties puts the ones left out back to MapLibre's defaults,
  // which made these small dots large and grey (b240 to b256).
  LineLayerProperties _aheadLine(double opacity) => LineLayerProperties(
      lineColor: _aheadColor, lineWidth: 3.0, lineOpacity: opacity, lineJoin: 'round', lineCap: 'round');
  CircleLayerProperties _aheadDots(double opacity) =>
      CircleLayerProperties(circleRadius: kDotPx / 2, circleColor: _aheadColor, circleOpacity: opacity);

  /// Every layer of the trip, which a playing replay draws itself instead.
  static const _layers = [
    'hotspots', 'route-ghost', 'route-casing', 'route-line', 'dots-ghost', 'dots', //
    'ends', 'catch-halo', 'catch-pin', 'boat',
  ];

  // ---- Map setup ----

  LatLngBounds? _bounds() {
    final b = widget.data.trip.stats.bounds ??
        GeoBounds.of([for (final p in _data.track) (p.lat, p.lon)]);
    if (b == null) return null;
    // Pad a single-point trip so the camera has something to fit.
    const e = 0.002;
    return LatLngBounds(
      southwest: LatLng(b.minLat - (b.maxLat == b.minLat ? e : 0), b.minLon - (b.maxLon == b.minLon ? e : 0)),
      northeast: LatLng(b.maxLat + (b.maxLat == b.minLat ? e : 0), b.maxLon + (b.maxLon == b.minLon ? e : 0)),
    );
  }

  void fitRoute({bool animate = true}) {
    if (_playing || _stage) return; // a playing replay has the camera
    _shown = null;
    final m = _map, b = _bounds();
    if (m == null || b == null) return;
    final u = CameraUpdate.newLatLngBounds(b, left: 48, right: 48, top: 110, bottom: widget.bottomPadding + 32);
    animate ? m.animateCamera(u, duration: const Duration(milliseconds: 700)) : m.moveCamera(u);
  }

  Future<void> _onStyleLoaded() async {
    final m = _map;
    if (m == null) return;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    _waysShown = widget.ways;
    await m.addGeoJsonSource('route', _routeGeoJson());
    await m.addGeoJsonSource('ends', _endsGeoJson());
    await m.addGeoJsonSource('catches', _catchesGeoJson());
    await m.addGeoJsonSource('boat', _empty);
    final heat = _heat;
    await m.addGeoJsonSource('heat', _heatGeoJson);

    final speedColor = [
      'interpolate',
      ['linear'],
      ['get', 'speed'],
      for (final (kmh, c) in speedRamp) ...[kmh, colorHex(c)],
    ];

    final lat = _data.track.isEmpty ? 0.0 : _data.track.first.lat;
    await m.addHeatmapLayer(
        'heat',
        'hotspots',
        _hotspots(),
        filter: _always);
    // The whole route, faded, shown under the revealed part during a replay.
    await m.addLineLayer(
        'route',
        'route-ghost',
        _aheadLine(0),
        filter: _drift,
        enableInteraction: false);
    await m.addLineLayer(
        'route',
        'route-casing',
        LineLayerProperties(
            lineColor: _outline, lineWidth: 7.5, lineOpacity: 0.85, lineJoin: 'round', lineCap: 'round'),
        filter: _drift,
        enableInteraction: false);
    await m.addLineLayer(
        'route',
        'route-line',
        _driftLine(_driftShown = _track.driftColors()),
        filter: _drift,
        enableInteraction: false);
    await m.addGeoJsonSource('dots', _dotsGeoJson());
    await m.addCircleLayer('dots', 'dots-ghost',
        _aheadDots(0),
        filter: _dots, enableInteraction: false);
    await m.addCircleLayer(
        'dots',
        'dots',
        CircleLayerProperties(
          circleRadius: kDotPx / 2,
          circleColor: speedColor,
          circleStrokeColor: _outline,
          circleStrokeWidth: kDotEdge,
        ),
        filter: _dots,
        enableInteraction: false);
    await m.addCircleLayer(
        'ends',
        'ends',
        CircleLayerProperties(
          circleRadius: markPx(6, lat),
          circleColor: ['match', ['get', 'kind'], 'start', '#16a34a', '#dc2626'],
          circleStrokeColor: '#ffffff',
          circleStrokeWidth: markPx(2.5, lat),
        ),
        enableInteraction: false);
    await m.addCircleLayer(
        'catches',
        'catch-halo',
        CircleLayerProperties(circleRadius: markPx(12, lat, kLeastCatch), circleColor: _outline, circleOpacity: 0.8),
        filter: _always,
        enableInteraction: false);
    await m.addCircleLayer(
        'catches',
        'catch-pin',
        CircleLayerProperties(
          circleRadius: markPx(8.5, lat, kLeastCatch),
          circleColor: ['get', 'color'],
          circleStrokeColor: '#ffffff',
          circleStrokeWidth: markPx(2.5, lat, kLeastCatch),
        ),
        filter: _always);
    unawaited(_addVehicles(m, ratio)); // the layer shows them once they're in
    await m.addSymbolLayer(
        'boat',
        'boat',
        SymbolLayerProperties(
          iconSize: markPx(1, lat),
          iconImage: const ['concat', 'by-', ['get', 'by']],
          iconRotate: const ['get', 'heading'],
          iconRotationAlignment: 'map',
          iconAllowOverlap: true,
          iconIgnorePlacement: true,
        ),
        enableInteraction: false);

    m.onFeatureTapped.clear(); // the style can load again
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
    if (heat != _heat) unawaited(_showHeat()); // switched while the style loaded
    if (!identical(_waysShown, widget.ways)) unawaited(_showTrack()); // came in while the style loaded
    if (_stage) {
      // the style loaded again under a playing replay
      await m.setLayersVisibility(_layers, false);
      return;
    }
    if (!_fitted) fitRoute(animate: false);
    _fitted = true;
    if (_want != _have) unawaited(_apply());
    // The second map for the replay, once this one has had time to load.
    if (!_two && _data.track.length > 1) {
      Future<void>.delayed(const Duration(milliseconds: 1500), () {
        if (!mounted) return;
        setState(() => _two = true);
        unawaited(_tour());
      });
    }
  }

  Future<void> _addVehicles(MapLibreMapController m, double ratio) async {
    try {
      for (final by in By.values) {
        final png = await vehiclePng(by, _track.crew, kVehiclePx * ratio);
        if (!mounted) return;
        await m.addImage('by-${by.name}', png, false, ratio);
      }
    } catch (_) {
      // the map went away
    }
  }

  bool _fitted = false;
  bool _touring = false;

  /// Sends the second map, under the first, through the replay's views once,
  /// so the phone has them before they're needed.
  Future<void> _tour() async {
    try {
      await _twoReady.future.timeout(const Duration(seconds: 20));
    } catch (_) {
      return; // no signal
    }
    if (!mounted || _playing || _stage) return;
    setState(() => _touring = true); // a map that isn't drawn may not load
    for (final v in _viewsAt(_viewSpeed)) {
      if (!mounted || _playing || _stage) break;
      await _load(1, _fit(v));
    }
    if (mounted) setState(() => _touring = false);
  }

  // ---- Replay ----
  //
  // Paused or moved by hand, the replay is layers on the map, so it can be
  // looked around in. Playing, it has to be smooth, and the live map isn't: it
  // draws every road and name again for each step of a zoom (Jason,
  // 2026-12-28: "The lag is better but not good"). So a playing replay leaves
  // the maps alone. There are two. One shows this view with the track, catches
  // and boat drawn over it ([ReplayTrackPainter]). The other goes to the next
  // view, out of sight, and loads it. To zoom, the phone only scales and fades
  // the two finished pictures.

  /// Shows the trip up to [t] (ms), or the whole trip when null. [speed] is
  /// the replay's speed (trip time per screen time), for how long views stay.
  void setReplayTime(int? t, {int speed = 60, bool playing = false}) {
    _want = t ?? _whole;
    _track.speed = speed;
    if (t != null && playing) {
      if (!_playing) {
        _playing = true;
        unawaited(_play(speed));
      } else if (_stage) {
        _time.value = t;
        if (!_moving) _ready(speed);
      } else if (_styleReady && !_moving) {
        // no second map (still loading, or no signal): the map's own layers
        if (!_updating) unawaited(_apply());
      }
      return;
    }
    _playing = false;
    if (_stage) {
      if (t != null) _time.value = t;
      unawaited(_leave());
      return;
    }
    _move++;
    _moving = false;
    if (_styleReady && !_updating) unawaited(_apply());
    if (t == null) {
      if (_shown != null) fitRoute();
    } else {
      _followLive(speed);
    }
  }

  bool _playing = false;

  /// Whether the camera is on its way to another view. The replay stands still
  /// meanwhile (Jason, 2026-12-28: "The action needs to stop while zooming").
  bool get moving => _moving;
  bool _moving = false;
  int _move = 0; // counts the moves, so an old one ending doesn't end a new one

  /// Whether a playing replay should be in another view by now. It stays in
  /// this one until [zoom], so the trip screen can show a photo first
  /// (ReplayTurns).
  bool zoomDue(int speed) {
    if (!_playing || _moving || _size.isEmpty) return false;
    final vs = _viewsAt(speed);
    if (vs.isEmpty) return false;
    final v = vs[_viewAt(vs, _want)];
    if (_stage) return !_cams[_front]!.sameAs(_fit(v), _size.height);
    return _styleReady && v != _shown;
  }

  /// Starts the move to the view for now, once that has loaded (2.5 s at most).
  void zoom(int speed) {
    if (!zoomDue(speed)) return;
    if (!_stage) {
      _followLive(speed);
      return;
    }
    final vs = _viewsAt(speed), c = _fit(vs[_viewAt(vs, _want)]);
    unawaited(_load(1 - _front, c));
    if (_loaded[1 - _front]) unawaited(_go(c, speed));
  }

  /// When the camera changes view.
  List<int> zoomTimes(int speed) => [for (final v in _viewsAt(speed).skip(1)) v.t];

  /// When the camera next changes view after [t], or null.
  int? nextView(int t, int speed) {
    for (final v in _viewsAt(speed)) {
      if (v.t > t) return v.t;
    }
    return null;
  }

  List<ReplayView>? _views;
  int _viewSpeed = 60;
  List<Way>? _viewWays;
  List<ReplayView> _viewsAt(int speed) {
    if (_views == null || _viewSpeed != speed || !identical(_viewWays, widget.ways)) {
      _views = replayViews(_data.track, _drifts, speed, ways: widget.ways);
      _viewSpeed = speed;
      _viewWays = widget.ways;
    }
    return _views!;
  }

  /// The number of the view at [t].
  static int _viewAt(List<ReplayView> vs, int t) {
    var i = 0;
    while (i + 1 < vs.length && vs[i + 1].t <= t) {
      i++;
    }
    return i;
  }

  ReplayCamera _fit(ReplayView v) => ReplayCamera.fit(v.box, _size.width, _size.height,
      left: 40, right: 40, top: 110, bottom: widget.bottomPadding + 24);

  // ---- Playing: two maps ----

  Size _size = Size.zero;
  bool _two = false; // the second map is on the screen, under the first
  final _twoReady = Completer<void>();
  bool _stage = false; // the replay is drawn over the maps
  final _maps = <MapLibreMapController?>[null, null];
  final _idle = <Completer<void>?>[null, null];
  final _cams = <ReplayCamera?>[null, null]; // where each map is
  final _loads = <Future<void>?>[null, null]; // done once it has all it shows
  final _loaded = [false, false];
  int _front = 0;
  bool _going = false; // on the way from the front map's view to the other's
  bool _dissolve = false; // the views are too far apart to slide between
  late final _zoom = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));
  late final _eased = CurvedAnimation(parent: _zoom, curve: Curves.easeInOutCubic);
  final _time = ValueNotifier<int>(0);
  late ReplayTrack _track = _makeTrack();
  ReplayTrack _makeTrack() => ReplayTrack(_data, _drifts, _trackDots, walks: _walks);

  /// Sends map [i] to [c] and loads what it shows there.
  Future<void> _load(int i, ReplayCamera c) {
    if (_cams[i] == c && _loads[i] != null) return _loads[i]!;
    _cams[i] = c;
    _loaded[i] = false;
    return _loads[i] = () async {
      try {
        await _maps[i]!.moveCamera(CameraUpdate.newCameraPosition(CameraPosition(target: LatLng(c.lat, c.lon), zoom: c.zoom)));
        if (_cams[i] != c) return;
        final idle = _idle[i] = Completer<void>();
        // with no signal, or already there, it may never say
        await idle.future.timeout(const Duration(milliseconds: 2500));
      } catch (_) {}
      if (_cams[i] == c) _loaded[i] = true;
    }();
  }

  void _onIdle(int i) {
    final c = _idle[i];
    _idle[i] = null;
    if (c != null && !c.isCompleted) c.complete();
  }

  Future<void> _play(int speed) async {
    final m = _map, move = ++_move;
    if (m == null || !_styleReady) return;
    _moving = true;
    try {
      if (!_twoReady.isCompleted) {
        if (!_two) setState(() => _two = true);
        await _twoReady.future.timeout(const Duration(seconds: 4));
        if (move != _move) return;
      }
      if (!_stage) {
        var p = await m.queryCameraPosition();
        if (move != _move || p == null) return;
        if (p.bearing != 0 || p.tilt != 0) {
          p = CameraPosition(target: p.target, zoom: p.zoom);
          await m.moveCamera(CameraUpdate.newCameraPosition(p));
          if (move != _move) return;
        }
        _time.value = _want;
        _front = 0;
        _cams[0] = ReplayCamera.of(p.target.latitude, p.target.longitude, p.zoom);
        _loads[0] = Future.value();
        setState(() => _stage = true);
        await WidgetsBinding.instance.endOfFrame; // the drawn track is up before the map's goes
      }
      if (move != _move) return;
      await m.setLayersVisibility(_layers, false);
      if (move != _move) return;
      _moving = false;
      _ready(speed);
    } catch (_) {
      // No second map yet: the map's own layers show it this time.
    } finally {
      if (move == _move && !_going) _moving = false;
    }
  }

  /// Loads the view for now, or the next one ahead of time.
  void _ready(int speed) {
    final vs = _viewsAt(speed);
    if (vs.isEmpty || _size.isEmpty) return;
    final i = _viewAt(vs, _want), c = _fit(vs[i]);
    if (!_cams[_front]!.sameAs(c, _size.height)) {
      unawaited(_load(1 - _front, c));
    } else if (i + 1 < vs.length) {
      unawaited(_load(1 - _front, _fit(vs[i + 1])));
    }
  }

  Future<void> _go(ReplayCamera to, int speed) async {
    final move = ++_move, back = 1 - _front, from = _cams[_front]!;
    _moving = true;
    await _load(back, to);
    if (move != _move || !mounted) return;
    _track.prepare(from.k, to.k);
    setState(() {
      _going = true;
      _dissolve = from.bareTowards(to, _size.width, _size.height) > 0.15;
    });
    try {
      await _zoom.forward(from: 0).orCancel;
    } on TickerCanceled {
      // paused on the way
    }
    if (!mounted) return;
    if (move == _move) {
      _arrive();
      _moving = false;
      _ready(speed);
    }
  }

  void _arrive() {
    if (!_going) return;
    setState(() {
      _going = false;
      _front = 1 - _front;
    });
  }

  /// Paused, moved by hand or over: the first map takes over again, with its
  /// own layers, once it shows the same as the replay did.
  Future<void> _leave() async {
    final m = _map!, move = ++_move;
    _zoom.stop();
    _arrive();
    _moving = false;
    final vs = _views;
    if (_want != _whole && vs != null && vs.isNotEmpty) {
      final v = _shown = vs[_viewAt(vs, _want)];
      await _load(0, _fit(v));
    } else {
      final b = _bounds();
      if (b != null) {
        await _load(
            0,
            ReplayCamera.fit(
                GeoBounds(b.southwest.latitude, b.southwest.longitude, b.northeast.latitude, b.northeast.longitude),
                _size.width,
                _size.height,
                left: 48,
                right: 48,
                top: 110,
                bottom: widget.bottomPadding + 32));
      }
    }
    if (move != _move || !mounted) return;
    try {
      _settle = true;
      if (!_updating) await _apply();
      if (move != _move) return;
      _idle[0] = Completer<void>();
      await m.setLayersVisibility(_layers, true);
      await _idle[0]?.future.timeout(const Duration(milliseconds: 600));
    } catch (_) {}
    if (move != _move || !mounted) return;
    setState(() {
      _stage = false;
      _front = 0;
    });
    _cams[0] = _loads[0] = null; // it can be moved by hand now
  }

  double get _f => _going ? _eased.value : 0;
  ReplayCamera get _camera =>
      _going && !_dissolve ? _cams[_front]!.towards(_cams[1 - _front]!, _f) : _cams[_front]!;

  List<TrackLook> _looks() {
    final a = _cams[_front];
    if (a == null) return const [];
    final la = dotLevelAt(a.zoom);
    if (!_going) return [(camera: a, dotLevel: la, opacity: 1)];
    final b = _cams[1 - _front]!, lb = dotLevelAt(b.zoom);
    if (_dissolve) return [(camera: a, dotLevel: la, opacity: 1 - _f), (camera: b, dotLevel: lb, opacity: _f)];
    return [(camera: _camera, dotLevel: la + (lb - la) * _f, opacity: 1)];
  }

  // Whichever map is closest in lies over the other and fades: in on the way
  // in, out on the way out.
  int get _top {
    if (!_going) return _front;
    final back = 1 - _front;
    return _dissolve || _cams[back]!.k >= _cams[_front]!.k ? back : _front;
  }

  double _opacity(int i) {
    if (!_going || i != _top) return 1;
    if (_dissolve) return _f;
    return i == _front ? 1 - const Interval(0.35, 0.85).transform(_f) : const Interval(0.15, 0.65).transform(_f);
  }

  Matrix4 _place(int i) {
    final own = _cams[i];
    if (!_going || _dissolve || own == null) return Matrix4.identity();
    final c = _camera, s = c.k / own.k, w = _size.width / 2, h = _size.height / 2;
    return Matrix4.identity()
      ..translateByDouble((own.x - c.x) * c.k + w * (1 - s), (own.y - c.y) * c.k + h * (1 - s), 0, 1)
      ..scaleByDouble(s, s, 1, 1);
  }

  // ---- Not playing: the map itself ----

  ReplayView? _shown;

  void _followLive(int speed) {
    final m = _map;
    if (m == null || !_styleReady) return;
    final vs = _viewsAt(speed);
    if (vs.isEmpty) return;
    final v = vs[_viewAt(vs, _want)];
    if (v == _shown) return;
    _shown = v;
    unawaited(_moveLive(m, v));
  }

  Future<void> _moveLive(MapLibreMapController m, ReplayView v) async {
    final move = ++_move;
    _moving = true;
    try {
      final b = v.box;
      await m
          .animateCamera(
              CameraUpdate.newLatLngBounds(
                  LatLngBounds(southwest: LatLng(b.minLat, b.minLon), northeast: LatLng(b.maxLat, b.maxLon)),
                  left: 40,
                  right: 40,
                  top: 110,
                  bottom: widget.bottomPadding + 24),
              duration: const Duration(milliseconds: 1200))
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      // The style reloading, or no answer: the replay goes on.
    } finally {
      if (move == _move) _moving = false;
    }
  }

  bool _settle = false; // apply once more, even with no new time

  Future<void> _apply() async {
    final m = _map;
    if (m == null) return;
    _updating = true;
    try {
      // Platform calls are async; coalesce to the latest time while one runs.
      while (_have != _want || _settle) {
        final t = _want;
        final starting = _have == _whole;
        _settle = false;
        _have = t;
        final colours = _track.driftColors(t == _whole ? null : t);
        if (!listEquals(colours, _driftShown)) {
          await m.setLayerProperties('route-line', _driftLine(colours));
          _driftShown = colours;
        }
        if (t == _whole) {
          await m.setLayerFilter('route-line', _drift);
          await m.setLayerFilter('route-casing', _drift);
          await m.setLayerFilter('dots', _dots);
          await m.setLayerFilter('catch-pin', _always);
          await m.setLayerFilter('catch-halo', _always);
          await m.setLayerFilter('hotspots', _always);
          await m.setLayerProperties('route-ghost', _aheadLine(0));
          await m.setLayerProperties('dots-ghost', _aheadDots(0));
          await m.setGeoJsonSource('boat', _empty);
        } else {
          final shown = ['<=', ['get', 't'], t];
          if (starting) {
            await m.setLayerProperties('route-ghost', _aheadLine(kTrackAheadOpacity));
            await m.setLayerProperties('dots-ghost', _aheadDots(kTrackAheadOpacity));
          }
          await m.setLayerFilter('route-line', _and(_drift, shown));
          await m.setLayerFilter('route-casing', _and(_drift, shown));
          await m.setLayerFilter('dots', _and(_dots, shown));
          await m.setLayerFilter('catch-pin', shown);
          await m.setLayerFilter('catch-halo', shown);
          await m.setLayerFilter('hotspots', shown);
          final pos = positionAt(_data.track, t);
          if (pos != null) {
            await m.setGeoJsonSource('boat', _point(pos.$1, pos.$2, wayAt(widget.ways, t), _track.heading(t)));
          }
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
    return LayoutBuilder(builder: (context, box) {
      _size = box.biggest;
      final maps = [
        for (var i = 0; i < (_two ? 2 : 1); i++)
          AnimatedBuilder(
            key: ValueKey(i),
            animation: _zoom,
            child: i == 0 ? _liveMap() : _secondMap(),
            builder: (_, map) => Offstage(
              offstage: i == 1 && !_stage && !_touring,
              child: Opacity(opacity: _opacity(i), child: Transform(transform: _place(i), child: map)),
            ),
          ),
      ];
      return ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(key: const ValueKey('water'), color: _water),
            // A playing replay has the camera, so the maps take no touches.
            IgnorePointer(
              key: const ValueKey('maps'),
              ignoring: _stage,
              child: Stack(fit: StackFit.expand, children: _top == 0 ? maps.reversed.toList() : maps),
            ),
            if (_stage)
              IgnorePointer(
                key: const ValueKey('track'),
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: ReplayTrackPainter(
                        track: _track,
                        heat: _heat,
                        ways: widget.ways,
                        time: () => _time.value,
                        looks: _looks,
                        repaint: Listenable.merge([_time, _zoom])),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            Positioned(
              key: const ValueKey('credit'),
              left: 8,
              right: 44,
              bottom: widget.bottomPadding + 10,
              child: const IgnorePointer(
                child: Text(satelliteCredit,
                    style: TextStyle(color: Colors.white, fontSize: 9, shadows: [Shadow(blurRadius: 3)])),
              ),
            ),
          ],
        ),
      );
    });
  }

  /// Land and water only, for the replay's next view.
  Widget _secondMap() {
    final b = _bounds();
    return MapLibreMap(
      styleString: satelliteStyle,
      initialCameraPosition: CameraPosition(target: b == null ? const LatLng(0, 0) : _center(b), zoom: 12),
      onMapCreated: (c) => _maps[1] = c,
      onStyleLoadedCallback: () {
        if (!_twoReady.isCompleted) _twoReady.complete();
      },
      onMapIdle: () => _onIdle(1),
      compassEnabled: false,
      tiltGesturesEnabled: false,
      attributionButtonPosition: AttributionButtonPosition.bottomRight,
      attributionButtonMargins: Point(8, widget.bottomPadding + 8),
    );
  }

  static LatLng _center(LatLngBounds b) => LatLng(
      (b.southwest.latitude + b.northeast.latitude) / 2, (b.southwest.longitude + b.northeast.longitude) / 2);

  Widget _liveMap() {
    final b = widget.data.trip.stats.bounds;
    return MapLibreMap(
      styleString: satelliteStyle,
      initialCameraPosition: CameraPosition(
        target: b == null ? const LatLng(-33.85, 151.25) : LatLng(b.centerLat, b.centerLon),
        zoom: 12,
      ),
      onMapCreated: (c) => _map = _maps[0] = c,
      onMapIdle: () => _onIdle(0),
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
