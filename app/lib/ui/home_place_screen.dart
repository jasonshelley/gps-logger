import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../data/repository.dart';
import '../main.dart';
import 'logger_strip.dart';

const _mapStyle = 'https://tiles.openfreemap.org/styles/liberty';

/// Menu > Home: where trips start and end (docs/metrics.md, "Trips"). A trip
/// is the time the logger spends outside the circle round home: it starts
/// after about 30 s (30 fixes in a row) 100 m past the edge, and ends after
/// about 30 s back inside. The logger gets the home at the next sync.
class HomePlaceScreen extends StatefulWidget {
  const HomePlaceScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const HomePlaceScreen());

  @override
  State<HomePlaceScreen> createState() => _HomePlaceScreenState();
}

class _HomePlaceScreenState extends State<HomePlaceScreen> {
  static const radii = [50, 100, 200, 500];

  late Repository _repo;
  bool _loaded = false;
  HomeSetting? _saved;
  bool _pending = false;
  (double, double)? _centre;
  int _radius = defaultHomeRadiusM;
  (double, double)? _lastPosition;
  MapLibreMapController? _map;
  bool _styleReady = false;
  bool _locating = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _repo = AppScope.of(context).repo;
    _repo.addListener(_checkPending);
    _load();
  }

  /// A sync can take the change to the logger while this is open.
  Future<void> _checkPending() async {
    final pending = (await _repo.homePending()) != null;
    if (mounted && pending != _pending) setState(() => _pending = pending);
  }

  @override
  void dispose() {
    _repo.removeListener(_checkPending);
    super.dispose();
  }

  Future<void> _load() async {
    final saved = await _repo.home();
    final pending = await _repo.homePending();
    final last = await _repo.lastPosition();
    if (!mounted) return;
    setState(() {
      _saved = saved;
      _pending = pending != null;
      _centre = saved == null ? null : (saved.lat, saved.lon);
      _radius = saved?.radiusM ?? defaultHomeRadiusM;
      if (!radii.contains(_radius)) _radius = defaultHomeRadiusM;
      _lastPosition = last;
      _loaded = true;
    });
  }

  bool get _changed =>
      _centre != null && (_saved == null || _saved!.lat != _centre!.$1 || _saved!.lon != _centre!.$2 || _saved!.radiusM != _radius);

  Future<void> _save() async {
    final c = _centre;
    if (c == null) return;
    await _repo.setHome(HomeSetting(lat: c.$1, lon: c.$2, radiusM: _radius));
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Home saved. ${whenSent(AppScope.of(context).sync)}')));
    }
  }

  Future<void> _clear() async {
    await _repo.setHome(null);
    setState(() => _centre = null);
    await _load();
    unawaited(_draw());
  }

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  /// Puts home where the phone is now (standing at the ramp or mooring).
  Future<void> _placeHere() async {
    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _say('Location is off. Turn it on in quick settings, then try again.');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.deniedForever) {
        _say('The Big League isn\'t allowed your location. Allow it in Settings, then try again.');
        await Geolocator.openAppSettings();
        return;
      }
      if (perm == LocationPermission.denied) {
        _say('The Big League needs your location to put home where you are.');
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 30)));
      if (!mounted) return;
      _place((pos.latitude, pos.longitude), move: true);
    } catch (e) {
      if (mounted) _say('Couldn\'t get your location: $e');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _place((double, double) p, {bool move = false}) {
    setState(() => _centre = p);
    unawaited(_draw());
    if (move) unawaited(_map?.animateCamera(CameraUpdate.newLatLngZoom(LatLng(p.$1, p.$2), 15)));
  }

  // ---- Map ----

  static Map<String, dynamic> _circle(double lat, double lon, int r) {
    const n = 64;
    final dLat = r / 111195.0;
    final dLon = dLat / math.cos(lat * math.pi / 180);
    final ring = [
      for (var i = 0; i <= n; i++)
        [lon + dLon * math.cos(2 * math.pi * i / n), lat + dLat * math.sin(2 * math.pi * i / n)],
    ];
    return {
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'properties': <String, Object>{},
          'geometry': {'type': 'Polygon', 'coordinates': [ring]},
        },
      ],
    };
  }

  static const _empty = {'type': 'FeatureCollection', 'features': <Object>[]};

  Future<void> _draw() async {
    final m = _map;
    if (m == null || !_styleReady) return;
    final c = _centre;
    try {
      await m.setGeoJsonSource('fence', c == null ? _empty : _circle(c.$1, c.$2, _radius));
      await m.setGeoJsonSource(
          'start',
          c == null ? _empty : _circle(c.$1, c.$2, _radius + 100));
    } catch (_) {
      // The style is reloading; it draws again when it's ready.
    }
  }

  Future<void> _onStyleLoaded() async {
    final m = _map;
    if (m == null) return;
    await m.addGeoJsonSource('start', _empty);
    await m.addGeoJsonSource('fence', _empty);
    await m.addLineLayer('start', 'start-line',
        const LineLayerProperties(lineColor: '#f59e0b', lineWidth: 2.0, lineDasharray: [2, 2]),
        enableInteraction: false);
    await m.addFillLayer('fence', 'fence-fill', const FillLayerProperties(fillColor: '#0e6e78', fillOpacity: 0.25),
        enableInteraction: false);
    await m.addLineLayer('fence', 'fence-line', const LineLayerProperties(lineColor: '#0e6e78', lineWidth: 2.5),
        enableInteraction: false);
    _styleReady = true;
    await _draw();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final start = _centre ?? _lastPosition ?? (-33.85, 151.25);
    return Scaffold(
      appBar: AppBar(title: const Text('Home')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              Expanded(
                child: MapLibreMap(
                  styleString: _mapStyle,
                  initialCameraPosition: CameraPosition(target: LatLng(start.$1, start.$2), zoom: 14),
                  onMapCreated: (c) => _map = c,
                  onStyleLoadedCallback: () {
                    _styleReady = false;
                    _onStyleLoaded();
                  },
                  onMapClick: (_, ll) => _place((ll.latitude, ll.longitude)),
                  rotateGesturesEnabled: false,
                  tiltGesturesEnabled: false,
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text(
                        _centre == null
                            ? 'Tap the map where home is (the ramp, marina or mooring), or use where you are. '
                                'With no home, trips go by day, and the logger only switches itself off indoors.'
                            : 'A trip starts once the logger is 100 m past the circle (the dashed line) for '
                                'about 30 seconds, and ends about 30 seconds after it\'s back inside. Only at home, after an hour idle, '
                                'does the logger switch itself off.',
                        style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                    const SizedBox(height: 10),
                    SegmentedButton<int>(
                      segments: [for (final r in radii) ButtonSegment(value: r, label: Text('$r m'))],
                      selected: {_radius},
                      onSelectionChanged: (v) {
                        setState(() => _radius = v.first);
                        unawaited(_draw());
                      },
                    ),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 4, children: [
                      TextButton.icon(
                        onPressed: _locating ? null : _placeHere,
                        icon: _locating
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.person_pin_circle_rounded),
                        label: const Text('Where I am'),
                      ),
                      if (_lastPosition != null)
                        TextButton.icon(
                          onPressed: () => _place(_lastPosition!, move: true),
                          icon: const Icon(Icons.my_location_rounded),
                          label: const Text('Where the logger last was'),
                        ),
                      if (_saved != null)
                        TextButton.icon(
                          onPressed: _clear,
                          icon: const Icon(Icons.delete_outline_rounded),
                          label: const Text('Clear home'),
                        ),
                    ]),
                    if (_pending && !_changed)
                      Text('Waiting to go to the logger at the next sync.',
                          style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    const SizedBox(height: 4),
                    FilledButton(onPressed: _changed ? _save : null, child: const Text('Save home')),
                  ]),
                ),
              ),
            ]),
    );
  }
}
