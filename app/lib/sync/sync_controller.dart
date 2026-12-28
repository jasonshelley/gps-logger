import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:universal_ble/universal_ble.dart';

import '../ble/ble_link.dart';
import '../ble/protocol.dart';
import '../data/repository.dart';
import '../firmware/firmware.dart';
import '../ui/format.dart';
import 'logger_session.dart';
import 'permissions.dart';

enum SyncPhase {
  idle,
  needsPermission, // explain, then ask
  permissionBlocked, // only Settings can fix it
  bluetoothOff,
  bluetoothUnsupported,
  scanning,
  notFound,
  connecting,
  checking, // anglers and STATUS
  transferring,
  done,
  failed,
}

class SyncSummary {
  /// Pieces received, checked, saved and acknowledged.
  int pieces = 0;
  int bytes = 0;
  int newPoints = 0;
  int newCatches = 0;
  int undatedCatches = 0;
  int undoneCatches = 0;
  int powerReadings = 0;
  int badRows = 0;

  /// Files on the card the logger couldn't read, so they're missing here.
  int unreadFiles = 0;

  /// Local days with new track points (YYYYMMDD).
  final Set<int> trackDays = {};
  final Set<int> tripIds = {};
  final List<String> failures = [];

  bool get anythingNew => pieces > 0;
}

/// What happened to the anglers in this sync.
enum AnglersOutcome { none, read, sent, failed }

/// Runs one sync (docs/ble-protocol.md, protocol v5): permission,
/// Bluetooth, scan, connect, HELLO with this phone's id, the anglers, then
/// piece after piece: download, check the CRC, save, and only then ACK, so
/// the logger never counts something this phone hasn't stored.
class SyncController extends ChangeNotifier {
  SyncController(this.repo);

  final Repository repo;

  SyncPhase phase = SyncPhase.idle;
  String? deviceName;
  String? error;

  /// The logger's streams as it reported them at the start.
  List<StreamEvent> streams = [];

  /// Bytes to come at the start of the run, and received since.
  int totalBytes = 0;
  int receivedBytes = 0;

  /// The piece being received: "Track · Sun 30 Nov", say.
  String? current;
  SyncSummary summary = SyncSummary();
  AnglersOutcome anglers = AnglersOutcome.none;
  String? anglersError;
  DateTime? _transferStart;

  /// The logger's firmware, read at the start of the sync (null if its
  /// firmware is too old to say), and the build this app carries.
  FwInfoEvent? loggerFirmware;
  int? bundledBuild;

  /// This app carries newer firmware than the logger runs, and the logger can
  /// take it over Bluetooth.
  bool get firmwareUpdateAvailable {
    final f = loggerFirmware, b = bundledBuild;
    return f != null && b != null && f.keyReady && b > f.build;
  }

  BleLoggerTransport? _transport;
  LoggerSession? _session;
  StreamSubscription<AvailabilityState>? _btSub;
  bool _cancelled = false;
  bool _finishingPiece = false; // saved or saving, ACK not yet done
  bool _running = false;

  bool get busy => _running;

  /// Bytes per second over the current run.
  double? get speed {
    final s = _transferStart;
    if (s == null) return null;
    final secs = DateTime.now().difference(s).inMilliseconds / 1000;
    if (secs < 1) return null;
    return receivedBytes / secs;
  }

  void _set(SyncPhase p, {String? err}) {
    debugPrint('[sync] ${p.name}${err != null ? ': $err' : ''}');
    phase = p;
    error = err;
    notifyListeners();
  }

  Future<void> start() async {
    if (_running) return;
    _running = true;
    _cancelled = false;
    _finishingPiece = false;
    summary = SyncSummary();
    anglers = AnglersOutcome.none;
    anglersError = null;
    streams = [];
    totalBytes = 0;
    receivedBytes = 0;
    current = null;
    deviceName = null;
    _transferStart = null;
    try {
      await _run();
    } finally {
      _running = false;
      await _closeLink();
      notifyListeners();
    }
  }

  /// Called from the permission rationale screen's button.
  Future<void> requestPermission() async {
    final r = await BlePermissions.request();
    if (r == PermissionState.granted) {
      unawaited(start());
    } else {
      _set(r == PermissionState.blocked ? SyncPhase.permissionBlocked : SyncPhase.needsPermission);
    }
  }

  Future<void> enableBluetooth() async {
    try {
      await UniversalBle.enableBluetooth();
    } catch (_) {
      // Newer Android may refuse; the screen tells the person to use quick settings.
    }
  }

  Future<void> cancel() async {
    debugPrint('[sync] cancelled');
    _cancelled = true;
    // A piece that is already saved still gets its ACK; the run stops
    // straight after it and closes the link itself.
    if (!_finishingPiece) await _teardown();
    if (phase != SyncPhase.done) _set(SyncPhase.idle);
  }

  Future<void> _teardown() async {
    await _btSub?.cancel();
    _btSub = null;
    await _closeLink();
  }

  Future<void> _closeLink() async {
    _session?.dispose();
    _session = null;
    final t = _transport;
    _transport = null;
    await t?.close();
  }

  Future<void> _run() async {
    // 1. Permission.
    if (!await BlePermissions.granted()) {
      _set(SyncPhase.needsPermission);
      return;
    }

    // 2. Bluetooth on?
    final state = await UniversalBle.getBluetoothAvailabilityState();
    if (state == AvailabilityState.unsupported) {
      _set(SyncPhase.bluetoothUnsupported);
      return;
    }
    if (state != AvailabilityState.poweredOn) {
      _set(SyncPhase.bluetoothOff);
      // Carry on by itself once Bluetooth comes on.
      _btSub = UniversalBle.availabilityStream.listen((s) {
        if (s == AvailabilityState.poweredOn && phase == SyncPhase.bluetoothOff) {
          _btSub?.cancel();
          _btSub = null;
          Future<void>.delayed(const Duration(milliseconds: 600), start);
        }
      });
      return;
    }

    // 3. Find the logger.
    _set(SyncPhase.scanning);
    final BleDevice? device;
    try {
      device = await LoggerScanner.findLogger();
    } catch (e) {
      _set(SyncPhase.failed, err: 'Bluetooth scan failed: $e');
      return;
    }
    if (_cancelled) return;
    if (device == null) {
      _set(SyncPhase.notFound);
      return;
    }
    deviceName = device.name ?? advertisedName;

    // 4. Connect and say hello.
    _set(SyncPhase.connecting);
    try {
      _transport = await BleLoggerTransport.connect(device.deviceId);
      // cancel() during connect had no link to close yet.
      if (_cancelled) return;
      _session = LoggerSession(_transport!);
    } catch (e) {
      if (_cancelled) return;
      _set(SyncPhase.failed, err: _friendly(e, 'Couldn\'t connect to the logger'));
      return;
    }
    await runSession(_session!);
  }

  /// Everything after connecting, over [session]. Tests drive this with a
  /// fake logger.
  @visibleForTesting
  Future<void> runSession(LoggerSession session) async {
    _session ??= session;
    try {
      final hello = await session.hello(await repo.phoneId());
      debugPrint('[sync] logger v${hello.version}, chunk ${hello.chunk}, boot ${hello.boot}, '
          'clock ${hello.clockSet ? 'set' : 'not set'}');
      _set(SyncPhase.checking);
      await _checkFirmware(session);
      await _syncAnglers(session);
      await _syncHome(session);
      await _syncDemo(session);
      await _syncGps(session);
      await _syncFresh(session);
      if (_cancelled) return;
      streams = await session.status();
      totalBytes = streams.fold(0, (a, s) => a + s.unsynced);
      debugPrint('[sync] ${streams.map((s) => '${s.stream.name} ${s.unsynced}/${s.total}').join(', ')}');
    } catch (e) {
      if (_cancelled) return;
      _set(SyncPhase.failed, err: _friendly(e, 'Couldn\'t talk to the logger'));
      return;
    }

    // Each piece: download, check, save, ACK.
    _transferStart = DateTime.now();
    _set(SyncPhase.transferring);
    final pointTimes = <int>[];
    var crcRetries = 0;
    String? failure;
    while (!_cancelled) {
      final before = receivedBytes;
      try {
        var lastNotify = DateTime.now();
        final piece = await session.syncPiece(onProgress: (r, n) {
          receivedBytes = before + r;
          if (receivedBytes > totalBytes) totalBytes = receivedBytes; // rows logged since STATUS
          final now = DateTime.now();
          if (now.difference(lastNotify).inMilliseconds > 100) {
            lastNotify = now;
            notifyListeners();
          }
        });
        if (piece == null) {
          // SYNC_DONE
          summary.unreadFiles = session.unreadFiles;
          break;
        }
        if (_cancelled) break;
        // From here the piece is finished even if cancel() is called: saving
        // it and then not acknowledging would only mean it comes again.
        _finishingPiece = true;
        final r = await repo.importPiece(piece);
        current = describePiece(piece.stream, piece.day, r.days);
        await session.ack(piece);
        _finishingPiece = false;
        crcRetries = 0;
        receivedBytes = before + piece.bytes.length;
        if (receivedBytes > totalBytes) totalBytes = receivedBytes;
        summary.pieces++;
        summary.bytes += piece.bytes.length;
        summary.newPoints += r.newPoints;
        summary.powerReadings += r.power;
        summary.badRows += r.badRows;
        if (r.newPoints > 0) summary.trackDays.addAll(r.days);
        pointTimes.addAll(r.times);
        debugPrint('[sync] ${piece.stream.name} ${piece.day} @${piece.offset} +${piece.bytes.length}: '
            '${r.newPoints} points, ${r.events} events, ${r.power} power, ${r.badRows} bad');
        notifyListeners();
      } catch (e, st) {
        _finishingPiece = false;
        receivedBytes = before; // the piece comes again: don't count it twice
        debugPrint('[sync] piece error${_cancelled ? ' after cancel' : ''}: $e\n$st');
        if (_cancelled) break;
        if (e is TransferException && e.retryable && e.loggerError != null && crcRetries++ < 3) continue;
        failure = _friendly(e, 'Failed');
        summary.failures.add(failure);
        break;
      }
    }

    // Work out catches and trips from whatever arrived, even if the run stopped early.
    if (summary.pieces > 0) {
      final changes = await repo.afterImport(pointTimes: pointTimes);
      summary.newCatches = changes.newCatches;
      summary.undatedCatches = changes.undatedCatches;
      summary.undoneCatches = changes.undoneCatches;
      summary.tripIds.addAll(changes.tripIds);
    }
    if (_cancelled) return;
    if (failure != null) {
      _set(SyncPhase.failed,
          err: '$failure. Everything received so far is saved; the rest comes at the next sync.');
      return;
    }
    _set(SyncPhase.done);
  }

  /// Reads the logger's firmware build, to offer an update after the sync.
  Future<void> _checkFirmware(LoggerSession session) async {
    loggerFirmware = null;
    bundledBuild = (await FirmwareBundle.load())?.build;
    try {
      loggerFirmware = await session.fwInfo();
    } on TransferException catch (e) {
      if (e.loggerError == null) rethrow; // the link, not the question
      // Firmware from before updates over Bluetooth doesn't know FW_INFO.
    }
  }

  /// Sends a change to the anglers made on this phone, or reads the logger's.
  /// Never fails the sync: a change that can't be sent stays queued.
  Future<void> _syncAnglers(LoggerSession session) async {
    try {
      if (await repo.buttonsPending()) {
        final list = await repo.buttons();
        final got = await session.setAnglers([for (final p in list) (p.id, p.name, p.colour)]);
        await repo.anglersFromLogger(got, delivered: true);
        anglers = AnglersOutcome.sent;
      } else {
        await repo.anglersFromLogger(await session.anglers());
        anglers = AnglersOutcome.read;
      }
    } catch (e) {
      if (e is TransferException && e.loggerError == null) rethrow; // the link, not the anglers
      anglers = AnglersOutcome.failed;
      anglersError = _friendly(e, 'Couldn\'t set the anglers');
      debugPrint('[sync] anglers: $anglersError');
    }
  }

  /// Sends a home set or changed on this phone. Never fails the sync: one
  /// that can't be sent (older firmware) stays queued for the next sync.
  Future<void> _syncHome(LoggerSession session) async {
    try {
      final pending = await repo.homePending();
      if (pending == null) return;
      await session.setHome(pending.lat, pending.lon, pending.set ? pending.radiusM : 0);
      await repo.homeDelivered(pending);
    } catch (e) {
      if (e is TransferException && e.loggerError == null) rethrow; // the link, not the home
      debugPrint('[sync] home: ${_friendly(e, 'Couldn\'t set the home')}');
    }
  }

  /// Sends demo mode switched on this phone. Never fails the sync: a change that
  /// can't be sent (older firmware) stays queued for the next sync.
  Future<void> _syncDemo(LoggerSession session) async {
    try {
      final pending = await repo.loggerDemoPending();
      if (pending == null) return;
      await session.setDemo(pending);
      await repo.loggerDemoDelivered(pending);
    } catch (e) {
      if (e is TransferException && e.loggerError == null) rethrow; // the link, not the setting
      debugPrint('[sync] demo: ${_friendly(e, 'Couldn\'t switch demo mode')}');
    }
  }

  /// How often, and how many times, to ask whether the GPS chip has answered.
  @visibleForTesting
  Duration gpsPollEvery = const Duration(milliseconds: 500);
  static const _gpsPolls = 20;

  /// Sends the GPS features switched on this phone's Dev screen, waits a few
  /// seconds for the chip's answer, and keeps it for that screen. Never fails
  /// the sync: a change that can't be sent (older firmware) stays queued.
  Future<void> _syncGps(LoggerSession session) async {
    try {
      final pending = await repo.gpsFeaturesPending();
      var e = pending == null ? await session.gps() : await session.setGps(pending);
      for (var i = 0; pending != null && e.checking && i < _gpsPolls && !_cancelled; i++) {
        await Future<void>.delayed(gpsPollEvery);
        e = await session.gps();
      }
      await repo.gpsFromLogger(e, delivered: pending);
    } catch (e) {
      if (e is TransferException && e.loggerError == null) rethrow; // the link, not the settings
      debugPrint('[sync] GPS settings: ${_friendly(e, 'Couldn\'t set the GPS')}');
    }
  }

  /// Start fresh chosen on this phone: the logger archives its logs before
  /// anything syncs. If it can't (older firmware), the sync stops here rather
  /// than bring the old data back, and the request waits for the next sync.
  Future<void> _syncFresh(LoggerSession session) async {
    if (!await repo.freshPending()) return;
    try {
      final r = await session.startFresh();
      debugPrint('[sync] started fresh: the logger\'s old logs are in ${r.archive}');
      await repo.freshDelivered();
    } on TransferException catch (e) {
      if (e.loggerError == 1) {
        throw TransferException(
            'This logger\'s firmware can\'t start fresh yet. Update it (Settings, Logger firmware), then sync again.',
            retryable: false);
      }
      if (e.loggerError != null) {
        throw TransferException('The logger couldn\'t start fresh: ${e.message}', retryable: false);
      }
      rethrow;
    }
  }

  String _friendly(Object e, String fallback) {
    if (e is TransferException) return e.message;
    final s = e.toString();
    if (s.contains('Timeout') || s.contains('timed out')) return '$fallback: it took too long to answer';
    return '$fallback: $s';
  }

  @override
  void dispose() {
    _cancelled = true;
    _teardown();
    super.dispose();
  }
}

/// "Track · Sun 30 Nov", "Track · Sun 30 Nov to Mon 1 Dec", or "Battery ·
/// before the GPS had the time". [days] are the local days of its rows, as yyyymmdd, and
/// [file] the logger's file (0 for rows with no time).
String describePiece(LogStream stream, int file, Set<int> days) {
  final name = switch (stream) {
    LogStream.track => 'Track',
    LogStream.events => 'Catches and events',
    LogStream.power => 'Battery',
  };
  if (file == 0) return '$name · before the GPS had the time';
  if (days.isEmpty) return name;
  final sorted = days.toList()..sort();
  String day(int d) => Fmt.dayShort(DateTime(d ~/ 10000, (d ~/ 100) % 100, d % 100));
  return '$name · ${day(sorted.first)}${days.length > 1 ? ' to ${day(sorted.last)}' : ''}';
}
