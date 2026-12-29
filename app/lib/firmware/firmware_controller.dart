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

/// How the last update asked for went, until it's dismissed.
enum UpdateOutcome {
  restarting, // the logger took it, and is testing itself
  updated,
  failed,
}

/// Reads the logger's firmware and installs a new one over Bluetooth
/// (docs/ble-protocol.md, "Firmware updates").
class FirmwareController extends ChangeNotifier {
  FirmwareController(this.repo, this.link, {this.store, this.bundled = FirmwareBundle.load, this.onRead});

  final Repository repo;
  final LoggerLink link;

  /// Keeps each firmware sent, to go back to after a later app update.
  final FirmwareStore? store;

  /// The firmware this app carries.
  final Future<FirmwareImage?> Function() bundled;

  /// The logger said what it runs.
  final void Function(FwInfoEvent)? onRead;

  FirmwarePhase phase = FirmwarePhase.idle;
  String? error;

  /// The logger's firmware, as of the last check.
  FwInfoEvent? logger;

  /// Bytes of the update sent so far, and its size.
  int sent = 0;
  int total = 0;

  /// What this run sends, or null if it only checks.
  FirmwareImage? installing;
  UpdateOutcome? outcome;

  /// Why, when [outcome] is failed.
  String? problem;
  int? _sentBuild; // what the logger took, until it has said what it runs
  DateTime? _started;

  bool _running = false;
  bool _cancelled = false;
  bool _refused = false;

  bool get busy => _running || _loading;
  bool _loading = false;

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

  /// Puts the firmware this app carries on the logger.
  Future<void> updateToBundled() async {
    if (busy || _disposed) return;
    _loading = true;
    final FirmwareImage? img;
    try {
      img = await bundled();
      if (img != null) await store?.add(img);
    } catch (e) {
      outcome = UpdateOutcome.failed;
      problem = _friendly(e);
      _set(FirmwarePhase.failed, err: problem);
      return;
    } finally {
      _loading = false;
    }
    if (img != null) await run(install: img);
  }

  /// Puts away how the last update went.
  void dismiss() {
    outcome = null;
    notifyListeners();
  }

  /// Connects, reads the logger's firmware, and installs [install] if given.
  /// [allowOlder] lets the logger take a build no newer than its own.
  Future<void> run({FirmwareImage? install, bool allowOlder = false}) async {
    if (_running || _disposed) return;
    _recheck?.cancel();
    _running = true;
    _cancelled = false;
    installing = install;
    if (install != null) {
      outcome = null;
      _sentBuild = null;
    }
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
      // A check that couldn't reach the logger says nothing about the update.
      if (install != null && phase != FirmwarePhase.installed && !_cancelled) {
        outcome = UpdateOutcome.failed;
        problem = switch (phase) {
          FirmwarePhase.notFound => 'Couldn\'t find it. Check it\'s switched on and near the phone.',
          FirmwarePhase.bluetoothOff => 'Turn Bluetooth on, then try again.',
          FirmwarePhase.needsPermission => 'The app needs your OK to use Bluetooth.',
          FirmwarePhase.permissionBlocked =>
            'Bluetooth is turned off for this app. Turn it on in your phone\'s settings.',
          _ => error,
        };
      }
      if (install == null && outcome == UpdateOutcome.restarting) outcome = null;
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
      onRead?.call(logger!);
      loggerSaid(logger!);
      debugPrint('[firmware] logger build ${logger!.build} (${logger!.version}), '
          'last update ${logger!.result.name}, key ${logger!.keyReady}');
      if (install == null) {
        _set(FirmwarePhase.done);
        return;
      }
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
      _sentBuild = install.build;
      outcome = UpdateOutcome.restarting;
      _set(FirmwarePhase.installed);
    } catch (e) {
      _refused = e is TransferException && (e.loggerError != null || !e.retryable);
      if (!_cancelled) _set(FirmwarePhase.failed, err: _friendly(e));
    }
  }

  /// The logger said what it runs, here or in a sync: whether it kept the update.
  void loggerSaid(FwInfoEvent f) {
    logger = f;
    final sent = _sentBuild;
    if (sent == null) return;
    if (f.build == sent) {
      if (f.result == UpdateResult.onTrial) return; // still testing itself
      outcome = UpdateOutcome.updated;
    } else {
      outcome = UpdateOutcome.failed;
      problem = 'The new version didn\'t pass its own checks, so the logger went back to how it was.';
    }
    _sentBuild = null;
    if (!_disposed) notifyListeners();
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
