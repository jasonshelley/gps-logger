import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../ble/protocol.dart';
import '../firmware/firmware.dart';
import '../firmware/firmware_controller.dart';
import '../main.dart';
import 'format.dart';
import 'logger_strip.dart';

/// The logger's firmware: what it runs, what this app carries, and updating
/// it over Bluetooth (docs/releases.md, "Firmware updates over Bluetooth").
class FirmwareScreen extends StatefulWidget {
  const FirmwareScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const FirmwareScreen());

  @override
  State<FirmwareScreen> createState() => _FirmwareScreenState();
}

class _FirmwareScreenState extends State<FirmwareScreen> {
  FirmwareController? _c;
  FirmwareImage? _bundled;
  List<FirmwareImage> _stored = [];
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c != null) return;
    _c = FirmwareController(AppScope.of(context).repo, AppScope.of(context).sync.link)..addListener(_changed);
    _load();
  }

  Future<void> _load() async {
    final bundled = await FirmwareBundle.load();
    final store = FirmwareStore(Directory(p.join((await getApplicationDocumentsDirectory()).path, 'firmware')));
    if (bundled != null) await store.add(bundled); // so it can be gone back to after the next app update
    final stored = await store.all();
    if (!mounted) return;
    setState(() {
      _bundled = bundled;
      _stored = stored;
      _loaded = true;
    });
    if (_c!.link.inReach && !_c!.busy) unawaited(_c!.run()); // no need to ask
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _c?.removeListener(_changed);
    _c?.dispose();
    super.dispose();
  }

  Future<void> _install(FirmwareImage img, {required bool older}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(older ? 'Go back to build ${img.build}?' : 'Update to build ${img.build}?'),
        content: const Text('Keep the phone close to the logger for about a minute, then the logger restarts. It isn\'t '
            'recording for a few moments while it does. If the new firmware '
            'doesn\'t work, the logger goes back to the old one by itself. Nothing you\'ve logged is touched.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(older ? 'Go back' : 'Update')),
        ],
      ),
    );
    if (ok == true) await _c!.run(install: img, allowOlder: older);
  }

  @override
  Widget build(BuildContext context) {
    final c = _c!;
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final logger = c.logger;
    final bundled = _bundled;
    final newer = bundled != null && logger != null && bundled.build > logger.build;
    final older = logger == null ? <FirmwareImage>[] : _stored.where((f) => f.build < logger.build).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Logger firmware')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              if (c.link.records == false) ...[
                Text('$findOld Then check it.', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: 12),
              ],
              Card(
                child: ListTile(
                  leading: const Icon(Icons.inventory_2_outlined),
                  title: const Text('This app carries'),
                  subtitle: Text(bundled?.label ?? 'No firmware (a build made by hand)'),
                ),
              ),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.memory_rounded),
                  title: const Text('The logger runs'),
                  subtitle: Text(logger == null ? 'Not checked yet' : _loggerText(logger)),
                  trailing: c.busy
                      ? null
                      : TextButton(onPressed: () => c.run(), child: Text(logger == null ? 'Check' : 'Check again')),
                ),
              ),
              const SizedBox(height: 8),
              _status(context, c),
              if (!c.busy && newer && logger.keyReady) ...[
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () => _install(bundled, older: false),
                  icon: const Icon(Icons.system_update_alt_rounded),
                  label: Text('Update the logger to build ${bundled.build}'),
                ),
              ],
              if (!c.busy && logger != null && !newer && c.phase != FirmwarePhase.installed)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                      bundled == null
                          ? 'This app build has no firmware to install.'
                          : 'The logger is up to date with this app.',
                      style: t.bodyMedium),
                ),
              if (!c.busy && older.isNotEmpty && (logger?.keyReady ?? false)) ...[
                const SizedBox(height: 24),
                Text('Earlier firmware', style: t.titleSmall),
                Text('For a new build that misbehaves. Holding both catch buttons while turning the logger on, '
                    'for 3 s, also boots the firmware it had before.',
                    style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                for (final f in older)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(f.label),
                    trailing: OutlinedButton(onPressed: () => _install(f, older: true), child: const Text('Go back')),
                  ),
              ],
            ]),
    );
  }

  static String _loggerText(FwInfoEvent f) {
    final b = f.build == 0 ? 'a build made by hand' : 'build ${f.build}';
    final last = switch (f.result) {
      UpdateResult.updated => '\nLast update: installed and passed its self-test',
      UpdateResult.rolledBack => '\nLast update: failed its self-test, so the logger went back to the old firmware',
      UpdateResult.onTrial => '\nTesting the new firmware now (about a minute)',
      UpdateResult.none => '',
    };
    final key = f.keyReady ? '' : '\nNo update key: this firmware can only be updated by cable';
    return '$b (${f.version})$last$key';
  }

  Widget _status(BuildContext context, FirmwareController c) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    Widget line(IconData icon, String text, {Color? colour}) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon, color: colour),
          title: Text(text, style: t.bodyMedium),
        );
    switch (c.phase) {
      case FirmwarePhase.idle:
      case FirmwarePhase.done:
        return const SizedBox.shrink();
      case FirmwarePhase.needsPermission:
        return line(Icons.bluetooth_disabled_rounded, 'The app needs Bluetooth permission to reach the logger.');
      case FirmwarePhase.permissionBlocked:
        return line(Icons.bluetooth_disabled_rounded, 'Bluetooth permission is off for this app. Turn it on in Settings.');
      case FirmwarePhase.bluetoothOff:
        return line(Icons.bluetooth_disabled_rounded, 'Turn Bluetooth on, then check again.');
      case FirmwarePhase.scanning:
        return line(Icons.bluetooth_searching_rounded, 'Looking for the logger…');
      case FirmwarePhase.notFound:
        return line(Icons.search_off_rounded, 'No logger found. Is it switched on, and close by?${c.link.records == true ? '' : ' $findOld'}');
      case FirmwarePhase.connecting:
      case FirmwarePhase.checking:
        return line(Icons.bluetooth_connected_rounded, 'Connecting…');
      case FirmwarePhase.updating:
        final frac = c.total == 0 ? 0.0 : c.sent / c.total;
        final speed = c.speed;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Sending ${c.installing?.label ?? 'the update'}', style: t.bodyMedium),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: frac),
          const SizedBox(height: 4),
          Text(
              '${Fmt.bytes(c.sent)} of ${Fmt.bytes(c.total)}'
              '${speed != null ? ' · ${Fmt.bytes(speed.round())}/s' : ''}',
              style: t.bodySmall),
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: c.cancel, child: const Text('Cancel'))),
        ]);
      case FirmwarePhase.installed:
        return line(Icons.check_circle_rounded,
            'Installed. The logger is restarting and testing the new firmware. '
            'The app checks on it in about a minute.',
            colour: cs.primary);
      case FirmwarePhase.failed:
        return line(Icons.error_outline_rounded, c.error ?? 'Something went wrong', colour: cs.error);
    }
  }
}
