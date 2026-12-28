import 'package:flutter/material.dart';

import '../ble/protocol.dart';
import '../data/repository.dart';
import '../main.dart';
import 'sync_screen.dart';

/// Settings > Dev: how bright the logger's screen is, and the GPS module's
/// features (docs/gps-module.md), to try out. A change goes to the logger at the next sync, and the chip's own answer
/// comes back with it.
class DevScreen extends StatefulWidget {
  const DevScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const DevScreen());

  @override
  State<DevScreen> createState() => _DevScreenState();
}

class _DevScreenState extends State<DevScreen> {
  late Repository _repo;
  bool _loaded = false;
  bool _started = false;
  GpsFeatures _features = const GpsFeatures();
  bool _pending = false;
  ScreenLevels _levels = const ScreenLevels();
  bool _levelsPending = false;
  bool _dragging = false;
  (DateTime, GpsEvent)? _report;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _repo = AppScope.of(context).repo;
    _repo.addListener(_load); // a sync can finish while this is open
    _load();
  }

  @override
  void dispose() {
    _repo.removeListener(_load);
    super.dispose();
  }

  /// Stops as soon as the screen is closed, rather than reading on behind it.
  Future<void> _load() async {
    if (!mounted) return;
    final features = await _repo.gpsFeatures();
    if (!mounted) return;
    final pending = await _repo.gpsFeaturesPending();
    if (!mounted) return;
    final report = await _repo.gpsReport();
    if (!mounted) return;
    final levels = await _repo.screenLevels();
    if (!mounted) return;
    final levelsPending = await _repo.screenLevelsPending();
    if (!mounted) return;
    setState(() {
      if (!_dragging) _levels = levels;
      _levelsPending = levelsPending != null;
      _features = features;
      _pending = pending != null;
      _report = report;
      _loaded = true;
    });
  }

  Future<void> _set(GpsFeatures f) async {
    setState(() {
      _features = f; // the switch moves at once
      _pending = true;
    });
    await _repo.setGpsFeatures(f);
    await _load();
  }

  Future<void> _setLevels(ScreenLevels s) async {
    setState(() {
      _levels = s;
      _levelsPending = true;
      _dragging = false;
    });
    await _repo.setScreenLevels(s);
    await _load();
  }

  Widget _level({
    required IconData icon,
    required String title,
    required String about,
    required int value,
    required int min,
    required int max,
    required int step,
    required ScreenLevels Function(int) change,
  }) {
    final label = value == 0 ? 'Off' : '$value%';
    int of(double v) => v.round();
    return ListTile(
      leading: Icon(icon),
      title: Text('$title: $label'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(about),
          Slider(
            value: value.clamp(min, max).toDouble(),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: (max - min) ~/ step,
            label: label,
            semanticFormatterCallback: (v) => v < 1 ? 'Off' : '${v.round()}%',
            onChanged: (v) => setState(() {
              _dragging = true;
              _levels = change(of(v));
            }),
            onChangeEnd: (v) => _setLevels(change(of(v))),
          ),
        ],
      ),
    );
  }

  Future<void> _sync() async {
    await Navigator.of(context).push<int>(SyncScreen.route());
    await _load();
  }

  /// The chip's answer for one switch, or null when there's nothing to say yet.
  String? _status(bool on, bool Function(GpsFeatures) of, GpsSettingState Function(GpsEvent) state) {
    final r = _report?.$2;
    if (_pending && (r == null || of(r.features) != on)) {
      return on ? 'Switches on at the next sync.' : 'Switches off at the next sync.';
    }
    if (r == null) return null;
    return switch (state(r)) {
      GpsSettingState.ok => on ? 'On. The GPS chip confirmed it.' : null,
      GpsSettingState.refused => 'The GPS chip refused this change.',
      GpsSettingState.noAnswer => 'The GPS chip didn\'t answer.',
      GpsSettingState.checking => 'The GPS chip hadn\'t answered yet at the last sync.',
      GpsSettingState.unknown => null,
    };
  }

  Widget _switch({
    required IconData icon,
    required String title,
    required String about,
    required bool value,
    required String? status,
    required ValueChanged<bool> onChanged,
  }) {
    final theme = Theme.of(context);
    return SwitchListTile(
      secondary: Icon(icon),
      title: Text(title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(about),
          if (status != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(status,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w600)),
            ),
        ],
      ),
      value: value,
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Dev')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Text('Logger screen', style: t.titleLarge),
                ),
                _level(
                  icon: Icons.brightness_high_rounded,
                  title: 'Bright',
                  about: 'For 30 seconds after a press.',
                  value: _levels.bright,
                  min: ScreenLevels.floor,
                  max: 100,
                  step: 5,
                  change: (v) => ScreenLevels(bright: v, dim: _levels.dim),
                ),
                _level(
                  icon: Icons.brightness_low_rounded,
                  title: 'Dim',
                  about: 'The rest of the time. At 0 the screen goes off and the light shows the state.',
                  value: _levels.dim,
                  min: 0,
                  max: ScreenLevels.floor,
                  step: 1,
                  change: (v) => ScreenLevels(bright: _levels.bright, dim: v),
                ),
                if (_levelsPending)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text('The logger gets this at the next sync.',
                        style: t.bodyMedium?.copyWith(
                            color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600)),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Text('GPS module', style: t.titleLarge),
                ),
                _switch(
                  icon: Icons.sailing_rounded,
                  title: 'At sea mode',
                  about: 'Tells the GPS it\'s on a boat, so it expects no movement up or down.',
                  value: _features.sea,
                  status: _status(_features.sea, (f) => f.sea, (e) => e.sea),
                  onChanged: (on) => _set(_features.withSea(on)),
                ),
                _switch(
                  icon: Icons.satellite_alt_rounded,
                  title: 'SouthPAN corrections',
                  about: 'Uses Australia\'s free satellite corrections for a better position. '
                      'Switches power save off.',
                  value: _features.southPan,
                  status: _status(_features.southPan, (f) => f.southPan, (e) => e.southPan),
                  onChanged: (on) => _set(_features.withSouthPan(on)),
                ),
                _switch(
                  icon: Icons.battery_saver_rounded,
                  title: 'GPS power save',
                  about: 'The GPS rests between fixes. It can\'t get corrections this way, '
                      'so it switches SouthPAN off.',
                  value: _features.powerSave,
                  status: _status(_features.powerSave, (f) => f.powerSave, (e) => e.powerSave),
                  onChanged: (on) => _set(_features.withPowerSave(on)),
                ),
                if (_pending || _levelsPending)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: FilledButton.icon(
                      onPressed: _sync,
                      icon: const Icon(Icons.sync_rounded),
                      label: const Text('Sync now'),
                    ),
                  ),
                if (_report case (final at, final r)) ...[
                  const Divider(height: 32),
                  ListTile(
                    leading: const Icon(Icons.gps_fixed_rounded),
                    title: const Text('At the last sync'),
                    subtitle: Text([
                      MaterialLocalizations.of(context).formatMediumDate(at),
                      r.chipName.isEmpty ? 'GPS chip not known' : 'GPS chip: ${r.chipName}',
                      switch (r.quality) {
                        0 => 'No position',
                        2 => 'Position with corrections, ${r.sats} satellites',
                        _ => 'Position without corrections, ${r.sats} satellites',
                      },
                    ].join('\n')),
                  ),
                ],
              ],
            ),
    );
  }
}
