import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:universal_ble/universal_ble.dart';

import '../ble/ble_link.dart';
import '../ble/logger_link.dart';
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
  choosing, // bringing back: which archive, and which day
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

  /// Why the logger couldn't archive after Start fresh, if it couldn't.
  String? freshProblem;

  bool get anythingNew => pieces > 0;
}

/// A day to bring back from one of the logger's archives.
typedef ArchivePick = ({ArchiveEvent archive, DateTime from, DateTime until});

/// What happened to the anglers in this sync.
enum AnglersOutcome { none, read, sent, failed }

/// Runs one sync (docs/ble-protocol.md): permission,
/// Bluetooth, scan, connect, HELLO with this phone's id, the anglers, then
/// piece after piece: download, check the CRC, save, and only then ACK, so
/// the logger never counts something this phone hasn't stored.
///
/// It also syncs by itself: whenever [link] connects to a logger it found, and
/// when something is changed here for the logger while one is in reach.
class SyncController extends ChangeNotifier {
  SyncController(this.repo, {LoggerLink? link}) : link = link ?? LoggerLink(const BleRadio()) {
    this.link.onConnected = () => start(bringBack: false, auto: true);
    this.link.addListener(_linkChanged);
    repo.addListener(_sendPending);
    unawaited(_loadRecords());
  }

  final Repository repo;
  final LoggerLink link;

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

  /// Told what the logger runs, each time a sync asks.
  void Function(FwInfoEvent)? onFirmwareRead;

  /// The logger said what it runs outside a sync.
  void firmwareRead(FwInfoEvent f) {
    loggerFirmware = f;
    if (!_disposed) notifyListeners();
  }

  /// The logger tried an update and went back to what it had.
  bool get loggerRolledBack => loggerFirmware?.result == UpdateResult.rolledBack;

  /// This app carries newer firmware than the logger runs, and the logger can
  /// take it over Bluetooth.
  bool get firmwareUpdateAvailable {
    final f = loggerFirmware, b = bundledBuild;
    return f != null && b != null && f.keyReady && b > f.build;
  }

  /// This run brings a day back from what Start fresh put away on the logger's
  /// card, instead of syncing. The archive itself isn't changed.
  bool bringBack = false;

  /// The logger's archives, newest first, while [phase] is choosing.
  List<ArchiveEvent> archives = [];
  Completer<ArchivePick?>? _choice;

  /// Picks the archive and the day (this phone's time) to bring back.
  void choose(ArchiveEvent archive, DateTime day) {
    final c = _choice;
    if (c == null || c.isCompleted) return;
    c.complete((
      archive: archive,
      from: DateTime(day.year, day.month, day.day),
      until: DateTime(day.year, day.month, day.day + 1),
    ));
  }

  StreamSubscription<AvailabilityState>? _btSub;
  bool _cancelled = false;
  bool _retryable = true; // whether what failed could work next time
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
    if (_disposed) return;
    debugPrint('[sync] ${p.name}${err != null ? ': $err' : ''}');
    phase = p;
    error = err;
    notifyListeners();
  }

  /// Without [bringBack], runs what the last one did: "Try again".
  /// [auto] is a sync nobody asked for: it never asks for anything either.
  Future<void> start({bool? bringBack, bool auto = false}) async {
    if (_running || _held || _disposed) return;
    this.bringBack = bringBack ?? this.bringBack;
    archives = [];
    _running = true;
    _cancelled = false;
    _retryable = true;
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
      if (!this.bringBack) _tried = await _pending();
      await _run(auto);
      if (phase == SyncPhase.done) link.worked();
      if (phase == SyncPhase.failed) await link.drop(again: _retryable && !this.bringBack);
    } finally {
      _running = false;
      _ended?.complete();
      _ended = null;
      if (!_disposed) notifyListeners();
    }
    unawaited(_sendPending());
  }

  bool _held = false;
  Completer<void>? _ended;

  /// Runs [change] with no sync going on: one under way is stopped first, and
  /// none starts until it's finished. For Start fresh, which clears what a
  /// sync would still be adding to.
  Future<void> withoutSync(Future<void> Function() change) async {
    _held = true;
    try {
      if (_running) {
        final ended = _ended = Completer<void>();
        await cancel();
        await ended.future;
      }
      await change();
    } finally {
      _held = false;
    }
    unawaited(_sendPending());
  }

  /// The changes waiting for the logger when the last sync began.
  String? _tried;

  /// What's changed on this phone that the logger doesn't have yet, or null.
  Future<String?> _pending() async {
    final home = await repo.homePending();
    final gps = await repo.gpsFeaturesPending();
    final waiting = [
      if (await repo.buttonsPending()) 'anglers ${jsonEncode([for (final p in await repo.buttons()) p.toJson()])}',
      if (home != null) 'home ${jsonEncode(home.toJson())}',
      if (await repo.loggerDemoPending() case final on?) 'demo $on',
      if (gps != null) 'gps ${gps.flags}',
      if (await repo.screenLevelsPending() case final s?) 'screen $s',
      if (await repo.freshPending()) 'fresh ${await repo.freshSince()}',
    ];
    return waiting.isEmpty ? null : waiting.join('\n');
  }

  /// Sends a change to the logger straight away if one is in reach. One the
  /// logger didn't take in the last sync waits for the next.
  Future<void> _sendPending() async {
    if (_running || _held || _disposed || !link.inReach) return;
    final waiting = await _pending();
    if (waiting == null || waiting == _tried || !link.inReach) return;
    await start(bringBack: false, auto: true);
  }

  Future<void> _loadRecords() async {
    try {
      final v = _savedRecords = await repo.loggerRecords();
      link.records ??= v;
    } catch (e) {
      debugPrint('[sync] $e'); // the app is closing
    }
  }

  bool? _savedRecords;

  void _linkChanged() {
    if (link.records case final r? when r != _savedRecords) {
      _savedRecords = r;
      repo.setLoggerRecords(r).ignore();
    }
    if (phase == SyncPhase.scanning && link.state == LinkState.connecting) {
      deviceName = link.name;
      _set(SyncPhase.connecting);
    }
  }

  /// Puts away the result of the last sync.
  void dismiss() {
    if (!_running) _set(SyncPhase.idle);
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
    if (_choice?.isCompleted == false) _choice!.complete(null);
    // A piece on its way is still saved and acknowledged; the run stops after it.
    if (phase == SyncPhase.scanning) link.stopLooking();
    await _btSub?.cancel();
    _btSub = null;
    if (phase != SyncPhase.done) _set(SyncPhase.idle);
  }

  Future<void> _run(bool auto) async {
    if (!auto && !await _ready()) return;
    if (_cancelled) return;
    _set(SyncPhase.scanning);
    try {
      await link.run((session) async {
        if (_cancelled) return;
        deviceName = link.name;
        await runSession(session);
      });
    } on LoggerNotFound {
      if (!_cancelled) _set(SyncPhase.notFound);
    } on LookingStopped {
      return;
    } on ConnectFailed {
      if (!_cancelled) _set(SyncPhase.failed, err: 'Couldn\'t connect to the logger. Keep the phone close to it.');
    }
  }

  /// Permission and Bluetooth, asking for what's missing.
  Future<bool> _ready() async {
    // 1. Permission.
    if (!await BlePermissions.granted()) {
      _set(SyncPhase.needsPermission);
      return false;
    }

    // 2. Bluetooth on?
    final state = await UniversalBle.getBluetoothAvailabilityState();
    if (state == AvailabilityState.unsupported) {
      _set(SyncPhase.bluetoothUnsupported);
      return false;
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
      return false;
    }
    return true;
  }

  /// Everything after connecting, over [session]. Tests drive this with a
  /// fake logger.
  @visibleForTesting
  Future<void> runSession(LoggerSession session) async {
    // While Start fresh waits for the logger, what was logged before it was
    // chosen isn't kept (docs/ble-protocol.md, "Start fresh").
    final fresh = await repo.freshPending();
    var since = await repo.freshSince();
    ArchivePick? pick;
    try {
      final hello = await session.hello(await repo.phoneId());
      debugPrint('[sync] logger v${hello.version}, chunk ${hello.chunk}, boot ${hello.boot}, '
          'clock ${hello.clockSet ? 'set' : 'not set'}');
      _set(SyncPhase.checking);
      if (bringBack) {
        pick = await _openArchive(session, fresh);
        if (pick == null) return;
        since = pick.from.toUtc();
      } else {
        await _checkFirmware(session);
        await _syncAnglers(session);
        await _syncHome(session);
        await _syncDemo(session);
        await _syncGps(session);
        await _syncScreen(session);
      }
      if (_cancelled) return;
      streams = await session.status();
      totalBytes = streams.fold(0, (a, s) => a + s.unsynced);
      debugPrint('[sync] ${streams.map((s) => '${s.stream.name} ${s.unsynced}/${s.total}').join(', ')}');
    } catch (e) {
      if (_cancelled) return;
      _retryable = e is! TransferException || e.retryable;
      _set(SyncPhase.failed, err: _friendly(e, 'Couldn\'t talk to the logger'));
      return;
    }

    // Each piece: download, check, save, ACK.
    _transferStart = DateTime.now();
    _set(SyncPhase.transferring);
    final pointTimes = <int>[];
    final undated = <String>{};
    final until = pick?.until.toUtc();
    var inPass = 0; // pieces since the logger last had nothing more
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
          if (!fresh || summary.unreadFiles > 0) break;
          // Everything from before Start fresh was pressed is here. Older firmware
          // archives all it has, so ask again until nothing at all is left; one
          // that is still recording always has a little more.
          if (inPass > 0 && session.version < recordsWhileConnectedVersion) {
            inPass = 0;
            continue;
          }
          await _finishFresh(session, since);
          break;
        }
        final r = await repo.importPiece(piece, since: since, until: until, archive: pick?.archive.name);
        current = describePiece(piece.stream, piece.day, r.days);
        await session.ack(piece);
        crcRetries = 0;
        receivedBytes = before + piece.bytes.length;
        if (receivedBytes > totalBytes) totalBytes = receivedBytes;
        summary.pieces++;
        inPass++;
        if (pick != null) undated.addAll(r.undated);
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
      final changes = await repo.afterImport(pointTimes: pointTimes, since: since, until: until, undated: undated);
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
      final f = loggerFirmware = await session.fwInfo();
      onFirmwareRead?.call(f);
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

  /// Sends the screen levels set on this phone's Dev screen, or reads the
  /// logger's. Never fails the sync, the same as [_syncDemo].
  Future<void> _syncScreen(LoggerSession session) async {
    try {
      final pending = await repo.screenLevelsPending();
      await repo.screenFromLogger(await session.screen(pending), delivered: pending);
    } catch (e) {
      if (e is TransferException && e.loggerError == null) rethrow; // the link, not the setting
      debugPrint('[sync] screen: ${_friendly(e, 'Couldn\'t set the screen')}');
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

  /// Lists the logger's archives, waits for a choice, and opens it. Null if
  /// the person stopped instead.
  Future<ArchivePick?> _openArchive(LoggerSession session, bool fresh) async {
    if (fresh) {
      throw TransferException('Start fresh hasn\'t reached the logger yet. Sync first, then come back here.',
          retryable: false);
    }
    try {
      archives = (await session.archives()).where((a) => a.lastDay != 0).toList()
        ..sort((a, b) => b.name.compareTo(a.name));
    } on TransferException catch (e) {
      if (e.loggerError != 1) rethrow;
      throw TransferException(
          'This logger\'s firmware can\'t do this yet. Update it (Settings, Logger firmware), then try again.',
          retryable: false);
    }
    if (_cancelled) return null;
    final c = _choice = Completer<ArchivePick?>();
    _set(SyncPhase.choosing);
    final pick = await c.future;
    if (pick == null || _cancelled) return null;
    _set(SyncPhase.checking);
    await session.openArchive(pick.archive.name, _utcDay(pick.from),
        _utcDay(pick.until.subtract(const Duration(milliseconds: 1))), {LogStream.track, LogStream.events});
    return pick;
  }

  static int _utcDay(DateTime t) {
    final u = t.toUtc();
    return u.year * 10000 + u.month * 100 + u.day;
  }

  /// Start fresh was chosen on this phone at [since], and everything the logger
  /// has is here now: the logger archives what it logged before then. Firmware
  /// from before 2026-12-28 archives all of it, which by now is safe too.
  ///
  /// Not in the middle of a trip, so the logger's own trip isn't cut in two; it
  /// waits for a later sync, as it does if the logger refuses.
  Future<void> _finishFresh(LoggerSession session, DateTime? since) async {
    try {
      if ((await session.home()).away) return;
    } on TransferException catch (e) {
      if (e.loggerError == null) rethrow; // firmware from before homes: carry on
    }
    try {
      final r = await session.startFresh(since);
      debugPrint('[sync] started fresh: the logger\'s old logs are in ${r.archive}');
      await repo.freshDelivered();
    } on TransferException catch (e) {
      if (e.loggerError == null) rethrow; // the link
      summary.freshProblem = e.loggerError == 1
          ? 'This logger\'s firmware can\'t put its old logs away yet. Update it (Settings, Logger firmware).'
          : 'The logger couldn\'t put its old logs away (${e.message}). It tries again at the next sync.';
      debugPrint('[sync] start fresh: ${summary.freshProblem}');
    }
  }

  String _friendly(Object e, String fallback) {
    if (e is TransferException) return e.message;
    final s = e.toString();
    if (s.contains('Timeout') || s.contains('timed out')) return '$fallback: it took too long to answer';
    return '$fallback: $s';
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _cancelled = true;
    _btSub?.cancel();
    repo.removeListener(_sendPending);
    link.dispose();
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
