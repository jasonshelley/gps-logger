import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/cast_client.dart';
import '../core/review_server.dart';

const _channel = MethodChannel('catch_log/review');

/// Finds the Chromecasts on the Wi-Fi.
Future<List<CastDevice>> findTvs() async {
  final l = await _channel.invokeListMethod<Map<Object?, Object?>>('findTvs') ?? const [];
  return [for (final m in l) CastDevice(m['name']! as String, m['host']! as String, m['port']! as int)]
    ..sort((a, b) => a.name.compareTo(b.name));
}

enum _Step { idle, looking, choose, opening, playing }

/// Plays the review on a Chromecast from inside the app: one tap when there's
/// one TV, a choice when there are more, and then the phone is the remote.
/// Before, the button only opened Google Home, to mirror the whole phone
/// (Jason, 2026-12-29: "It just goes to my Google home app"). That's still
/// there for when this way doesn't work.
class CastPanel extends StatefulWidget {
  const CastPanel({
    super.key,
    required this.serve,
    required this.sharing,
    this.find = findTvs,
    this.address = wifiAddress,
    this.connect = CastClient.connect,
    this.patience = const Duration(seconds: 25),
  });

  final Future<ReviewServer> Function() serve;

  /// Whether the review is also shared by its address, and has to stay so.
  final bool Function() sharing;

  // Tests pass their own.
  final Future<List<CastDevice>> Function() find;
  final Future<String?> Function() address;
  final Future<CastClient> Function(CastDevice tv) connect;

  /// How long the TV has to get the review running.
  final Duration patience;

  @override
  State<CastPanel> createState() => _CastPanelState();
}

class _CastPanelState extends State<CastPanel> {
  _Step _step = _Step.idle;
  List<CastDevice> _tvs = const [];
  CastDevice? _tv;
  CastClient? _client;
  ReviewServer? _server;
  String? _trouble; // what went wrong, with the other way offered under it
  String? _mirrorHelp;

  @override
  void dispose() {
    unawaited(_client?.stop());
    super.dispose();
  }

  void _go(_Step s, {String? trouble}) {
    if (!mounted) return;
    setState(() {
      _step = s;
      _trouble = trouble;
      _mirrorHelp = null;
    });
  }

  Future<void> _look() async {
    _go(_Step.looking);
    if (await widget.address() == null) {
      return _go(_Step.idle, trouble: 'Join the same Wi-Fi as the TV first, then try again.');
    }
    try {
      _tvs = await widget.find();
    } catch (_) {
      _tvs = const [];
    }
    if (!mounted) return;
    if (_tvs.isEmpty) {
      return _go(_Step.idle, trouble: "Couldn't find a Chromecast. Check that the TV is on and on the same Wi-Fi, then try again.");
    }
    if (_tvs.length > 1) return _go(_Step.choose);
    await _open(_tvs.single);
  }

  Future<void> _open(CastDevice tv) async {
    _tv = tv;
    _go(_Step.opening);
    CastClient? client;
    try {
      final server = _server = await widget.serve();
      final address = await widget.address();
      if (address == null) throw const CastException('Join the same Wi-Fi as the TV first, then try again.');
      server.shared = true;
      await _awake(true);
      client = await widget.connect(tv);
      if (!mounted) return await client.stop();
      _client = client;
      final seen = server.nextWatch();
      await client.show(server.tvUrlOn(address));
      await seen.timeout(widget.patience,
          onTimeout: () => throw CastException("${tv.name} opened but couldn't play the review."));
      if (!mounted || _client != client) return;
      _go(_Step.playing);
    } catch (e) {
      await _hangUp(client);
      _go(_Step.idle, trouble: e is CastException ? e.message : "Couldn't cast the review.");
    }
  }

  Future<void> _hangUp(CastClient? c) async {
    _client = null;
    if (!widget.sharing()) {
      _server?.shared = false;
      await _awake(false);
    }
    if (c == null) return;
    if (c.isOpen) return c.stop();
    // the Wi-Fi dropped it, but the review may still be on the TV
    try {
      await (await widget.connect(_tv!)).stop();
    } on CastException {
      // the TV is off
    }
  }

  Future<void> _stop() async {
    final c = _client;
    _go(_Step.idle);
    await _hangUp(c);
  }

  Future<void> _awake(bool on) => _channel.invokeMethod<void>('keepAwake', {'on': on}).catchError((_) {});

  void _press(String key) {
    HapticFeedback.selectionClick();
    _server?.press(key);
  }

  /// The old way: Google Home mirrors the phone's screen.
  Future<void> _mirror() async {
    final how = await _channel.invokeMethod<String>('cast').catchError((_) => 'none');
    if (!mounted) return;
    setState(() => _mirrorHelp = switch (how) {
          'home' => 'In Google Home, open your Chromecast and tap Cast my screen. Then come back here and tap Start on this phone.',
          'settings' => 'Pick your TV there, then come back here and tap Start on this phone.',
          _ => 'Get the Google Home app, open your Chromecast in it and tap Cast my screen. Then tap Start on this phone.',
        });
  }

  Widget _busy(String text) => Row(children: [
        const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
        const SizedBox(width: 12),
        Expanded(child: Text(text)),
      ]);

  @override
  Widget build(BuildContext context) {
    return switch (_step) {
      _Step.looking => _busy('Looking for your TV…'),
      _Step.opening => _busy('Opening on ${_tv!.name}…'),
      _Step.choose => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Which TV?'),
            for (final tv in _tvs)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OutlinedButton.icon(
                    onPressed: () => _open(tv), icon: const Icon(Icons.tv_rounded), label: Text(tv.name)),
              ),
          ],
        ),
      _Step.playing => _remote(),
      _Step.idle => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_mirrorHelp ?? _trouble ?? 'Plays the review on the TV. This phone is the remote.'),
            const SizedBox(height: 12),
            Wrap(spacing: 8, children: [
              FilledButton.tonal(onPressed: _look, child: Text(_trouble == null ? 'Cast to the TV' : 'Try again')),
              if (_trouble != null)
                TextButton(onPressed: _mirror, child: const Text('Mirror the phone instead')),
            ]),
          ],
        ),
    };
  }

  Widget _remote() {
    Widget key(IconData icon, String tooltip, String k) => IconButton.filledTonal(
        onPressed: () => _press(k), icon: Icon(icon, size: 32), tooltip: tooltip, padding: const EdgeInsets.all(14));
    return Column(
      children: [
        Text('Playing on ${_tv!.name}. Keep this screen open.', textAlign: TextAlign.center),
        const SizedBox(height: 12),
        key(Icons.keyboard_arrow_up_rounded, 'Up', 'ArrowUp'),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            key(Icons.keyboard_arrow_left_rounded, 'Back a screen', 'ArrowLeft'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: FilledButton(
                onPressed: () => _press('Enter'),
                style: FilledButton.styleFrom(shape: const CircleBorder(), padding: const EdgeInsets.all(22)),
                child: const Text('OK'),
              ),
            ),
            key(Icons.keyboard_arrow_right_rounded, 'Next screen', 'ArrowRight'),
          ],
        ),
        key(Icons.keyboard_arrow_down_rounded, 'Down', 'ArrowDown'),
        const SizedBox(height: 8),
        Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
          TextButton.icon(
              onPressed: () => _press('m'), icon: const Icon(Icons.volume_up_rounded), label: const Text('Sound on or off')),
          TextButton.icon(onPressed: _stop, icon: const Icon(Icons.stop_rounded), label: const Text('Stop')),
        ]),
      ],
    );
  }
}
