import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../data/repository.dart';
import '../main.dart';

/// The logger's home area. Inside it the logger switches itself off after an
/// hour with nothing happening; outside it, never, so it can't switch off on
/// the water. Set from the phone's location; it goes to the logger at the
/// next sync.
class HomeAreaScreen extends StatefulWidget {
  const HomeAreaScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const HomeAreaScreen());

  @override
  State<HomeAreaScreen> createState() => _HomeAreaScreenState();
}

class _HomeAreaScreenState extends State<HomeAreaScreen> {
  static const _radii = [250, 500, 1000, 2000];

  late Repository _repo;
  LoggerHome? _home;
  bool _pending = false;
  bool _loaded = false;
  bool _locating = false;
  int _radius = LoggerHome.defaultRadiusM;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _repo = AppScope.of(context).repo;
    _load();
  }

  Future<void> _load() async {
    final home = await _repo.loggerHome();
    final pending = await _repo.loggerHomePending();
    if (!mounted) return;
    setState(() {
      _home = home;
      _pending = pending;
      if (home != null && _radii.contains(home.radiusM)) _radius = home.radiusM;
      _loaded = true;
    });
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _setHere() async {
    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _say('Location is off. Turn it on in quick settings, then try again.');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.deniedForever) {
        _say('Catch Log isn\'t allowed your location. Allow it in Settings, then try again.');
        await Geolocator.openAppSettings();
        return;
      }
      if (perm == LocationPermission.denied) {
        _say('Catch Log needs your location to set the logger\'s home.');
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 30)));
      await _repo.setLoggerHome(LoggerHome(pos.latitude, pos.longitude, _radius));
      await _load();
      _say('Home saved. The logger gets it at the next sync.');
    } catch (e) {
      _say('Couldn\'t get your location: $e');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _forget() async {
    await _repo.setLoggerHome(null);
    await _load();
    _say('Home forgotten. The logger forgets it at the next sync.');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final home = _home;
    return Scaffold(
      appBar: AppBar(title: const Text('Logger home')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              Text(
                'At home, the logger switches itself off after an hour with no movement, buttons or phone. '
                'Away from home it never does.',
                style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
              if (_pending) ...[
                const SizedBox(height: 12),
                Card(
                  color: cs.secondaryContainer,
                  child: const ListTile(
                    leading: Icon(Icons.sync_rounded),
                    title: Text('Waiting for the next sync'),
                    subtitle: Text('The logger gets this when you next sync.'),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.home_rounded),
                  title: Text(home == null ? 'No home set' : 'Within ${_metres(home.radiusM)} of'),
                  subtitle: Text(home == null
                      ? 'Until there is one, the logger stays on whenever it has had a GPS fix in the last 10 minutes.'
                      : '${home.lat.toStringAsFixed(5)}, ${home.lng.toStringAsFixed(5)}'),
                ),
              ),
              const SizedBox(height: 16),
              Text('Size of the home area', style: t.titleSmall),
              const SizedBox(height: 8),
              SegmentedButton<int>(
                segments: [for (final r in _radii) ButtonSegment(value: r, label: Text(_metres(r)))],
                selected: {_radius},
                onSelectionChanged: (s) => setState(() => _radius = s.first),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _locating ? null : _setHere,
                icon: _locating
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.my_location_rounded),
                label: Text(_locating ? 'Finding you…' : 'Set home to where I am'),
              ),
              if (home != null) ...[
                const SizedBox(height: 8),
                TextButton(onPressed: _forget, child: const Text('Forget home')),
              ],
            ]),
    );
  }
}

String _metres(int m) => m >= 1000 ? '${m ~/ 1000} km' : '$m m';
