import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:universal_ble/universal_ble.dart';

import '../ble/logger_link.dart';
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
  FirmwareController(this.repo, this.link);

  final Repository repo;
  final LoggerLink link;

  FirmwarePhase phase = FirmwarePhase.idle;
  String? error;

  /// The logger's firmware, as of the last check.
  FwInfoEvent? logger;

  /// Bytes of the update sent so far, and its size.
  int sent = 0;
  int total = 0;
  FirmwareImage? installing;
  DateTime? _started;

  bool _running = false;
  bool _cancelled = false;
  bool _refused = false;

  bool get busy => _running;

  Timer? _recheck; // sees whether the logger kept an update

  /// Bytes per second during the update.
  double? get speed {
    final s = _started;
    if (s == null) return null;
    final secs = DateTime.now().difference(s).inMilliseconds / 1000;
    return secs < 1 ? null : sent / secs;
  }

  void _set(FirmwarePhase p, {String? err}) {
    if (_disposed) return;
    debugPrint('[firmware] ${p.name}${err != null ? ': $err' : ''}');
    phase = p;
    error = err;
    notifyListeners();
  }

  /// Connects, reads the logger's firmware, and installs [install] if given.
  /// [allowOlder] lets the logger take a build no newer than its own.
  Future<void> run({FirmwareImage? install, bool allowOlder = false}) async {
    if (_running || _disposed) return;
    _recheck?.cancel();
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
      await link.run((session) async {
        if (!_cancelled) await runSession(session, install: install, allowOlder: allowOlder);
      });
      if (phase == FirmwarePhase.done) link.worked();
      if (phase == FirmwarePhase.installed) {
        await link.restarting();
        _recheck = Timer(LoggerLink.restartTime + const Duration(seconds: 5), () {
          if (phase == FirmwarePhase.installed) unawaited(run());
        });
      }
      // Something went wrong with the link, rather than the logger saying no.
      if (phase == FirmwarePhase.failed && !_refused) await link.drop(again: false);
    } on LoggerNotFound {
      if (!_cancelled) _set(FirmwarePhase.notFound);
    } on LookingStopped {
      return;
    } catch (e) {
      if (!_cancelled) _set(FirmwarePhase.failed, err: _friendly(e));
    } finally {
      _running = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Everything after connecting. Tests drive this with a fake logger.
  @visibleForTesting
  Future<void> runSession(LoggerSession session, {FirmwareImage? install, bool allowOlder = false}) async {
    _refused = false;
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
      _refused = e is TransferException && (e.loggerError != null || !e.retryable);
      if (!_cancelled) _set(FirmwarePhase.failed, err: _friendly(e));
    }
  }

  /// Stops the search, or an update on its way: closing the link cancels it on the logger.
  Future<void> cancel() async {
    _cancelled = true;
    if (phase == FirmwarePhase.scanning) link.stopLooking();
    if (phase == FirmwarePhase.updating) await link.drop(again: false);
    _set(FirmwarePhase.idle);
  }

  static String _friendly(Object e) {
    if (e is TransferException) return e.message;
    if (e is ConnectFailed) return 'Couldn\'t connect to the logger. Try again.';
    final s = e.toString();
    return s.startsWith('Exception: ') ? s.substring(11) : s;
  }

  bool _disposed = false;

  @override
  void dispose() {
    _recheck?.cancel();
    if (_running) cancel();
    _disposed = true;
    super.dispose();
  }
}
