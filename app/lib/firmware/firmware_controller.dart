import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:universal_ble/universal_ble.dart';

import '../ble/ble_link.dart';
import '../ble/protocol.dart';
import '../data/repository.dart';
import '../sync/logger_session.dart';
import '../sync/permissions.dart';
import 'firmware.dart';

enum FirmwarePhase {
  idle,
  needsPermission,
  permissionBlocked,
  bluetoothOff,
  scanning,
  notFound,
  connecting,
  checking,
  updating,
  installed, // the logger took it and is restarting into it
  done, // checked; nothing installed this time
  failed,
}

/// Reads the logger's firmware and installs a new one over Bluetooth
/// (docs/ble-protocol.md, "Firmware updates").
class FirmwareController extends ChangeNotifier {
  FirmwareController(this.repo);

  final Repository repo;

  FirmwarePhase phase = FirmwarePhase.idle;
  String? error;

  /// The logger's firmware, as of the last check.
  FwInfoEvent? logger;

  /// Bytes of the update sent so far, and its size.
  int sent = 0;
  int total = 0;
  FirmwareImage? installing;
  DateTime? _started;

  BleLoggerTransport? _transport;
  LoggerSession? _session;
  bool _running = false;
  bool _cancelled = false;

  bool get busy => _running;

  /// Bytes per second during the update.
  double? get speed {
    final s = _started;
    if (s == null) return null;
    final secs = DateTime.now().difference(s).inMilliseconds / 1000;
    return secs < 1 ? null : sent / secs;
  }

  void _set(FirmwarePhase p, {String? err}) {
    debugPrint('[firmware] ${p.name}${err != null ? ': $err' : ''}');
    phase = p;
    error = err;
    notifyListeners();
  }

  /// Connects, reads the logger's firmware, and installs [install] if given.
  /// [allowOlder] lets the logger take a build no newer than its own.
  Future<void> run({FirmwareImage? install, bool allowOlder = false}) async {
    if (_running) return;
    _running = true;
    _cancelled = false;
    try {
      if (!await BlePermissions.granted()) {
        final r = await BlePermissions.request();
        if (r != PermissionState.granted) {
          _set(r == PermissionState.blocked ? FirmwarePhase.permissionBlocked : FirmwarePhase.needsPermission);
          return;
        }
      }
      if (await UniversalBle.getBluetoothAvailabilityState() != AvailabilityState.poweredOn) {
        _set(FirmwarePhase.bluetoothOff);
        return;
      }
      _set(FirmwarePhase.scanning);
      final device = await LoggerScanner.findLogger();
      if (_cancelled) return;
      if (device == null) {
        _set(FirmwarePhase.notFound);
        return;
      }
      _set(FirmwarePhase.connecting);
      _transport = await BleLoggerTransport.connect(device.deviceId);
      if (_cancelled) return;
      await runSession(LoggerSession(_transport!), install: install, allowOlder: allowOlder);
    } catch (e) {
      if (!_cancelled) _set(FirmwarePhase.failed, err: _friendly(e));
    } finally {
      _running = false;
      await _close();
      notifyListeners();
    }
  }

  /// Everything after connecting. Tests drive this with a fake logger.
  @visibleForTesting
  Future<void> runSession(LoggerSession session, {FirmwareImage? install, bool allowOlder = false}) async {
    _session = session;
    try {
      _set(FirmwarePhase.checking);
      await session.hello(await repo.phoneId());
      try {
        logger = await session.fwInfo();
      } on TransferException catch (e) {
        if (e.loggerError == 1) {
          throw TransferException('This logger\'s firmware is too old to update over Bluetooth. '
              'It needs one update by cable first (docs/releases.md).', retryable: false);
        }
        rethrow;
      }
      debugPrint('[firmware] logger build ${logger!.build} (${logger!.version}), '
          'last update ${logger!.result.name}, key ${logger!.keyReady}');
      if (install == null) {
        _set(FirmwarePhase.done);
        return;
      }
      installing = install;
      sent = 0;
      total = install.bytes.length;
      _started = DateTime.now();
      _set(FirmwarePhase.updating);
      await session.updateFirmware(install.bytes, install.build, install.signature, allowOlder: allowOlder,
          onProgress: (s, t) {
        sent = s;
        total = t;
        notifyListeners();
      });
      _set(FirmwarePhase.installed);
    } catch (e) {
      if (!_cancelled) _set(FirmwarePhase.failed, err: _friendly(e));
    }
  }

  Future<void> cancel() async {
    _cancelled = true;
    await _close();
    _set(FirmwarePhase.idle);
  }

  Future<void> _close() async {
    _session?.dispose();
    _session = null;
    final t = _transport;
    _transport = null;
    await t?.close();
  }

  static String _friendly(Object e) {
    if (e is TransferException) return e.message;
    final s = e.toString();
    return s.startsWith('Exception: ') ? s.substring(11) : s;
  }

  @override
  void dispose() {
    _cancelled = true;
    _close();
    super.dispose();
  }
}
