import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../ble/protocol.dart';
import '../core/crc32.dart';

/// The radio link under a [LoggerSession]. The real one is Bluetooth LE
/// (`ble_link.dart`); tests use a fake logger.
abstract class LoggerTransport {
  /// TX notifications from the logger, one message each.
  Stream<Uint8List> get notifications;

  /// Fires once if the link drops.
  Future<void> get disconnected;

  /// Writes one command to RX, with response.
  Future<void> write(Uint8List data);

  /// Writes one command to RX without response: OTA_DATA, where the
  /// protocol's own window and acknowledgements pace the link.
  Future<void> writeFast(Uint8List data);
}

class TransferException implements Exception {
  TransferException(this.message, {this.retryable = true, this.loggerError});
  final String message;
  final bool retryable;

  /// The logger's ERROR code, when the logger refused the command.
  final int? loggerError;
  @override
  String toString() => message;
}

/// One piece of a segment, received and checked against SEGMENT_END.
class ReceivedPiece {
  const ReceivedPiece(this.stream, this.day, this.offset, this.bytes, this.crc);
  final LogStream stream;
  final int day;

  /// Where [bytes] start in the segment.
  final int offset;
  final Uint8List bytes;
  final int crc;

  /// Where the piece ends in the segment: what ACK names.
  int get end => offset + bytes.length;
}

/// Reassembles one piece from DATA messages and checks it against SEGMENT_END.
class PieceReceiver {
  PieceReceiver(this.segment) : _buf = Uint8List(segment.length);

  final SegmentEvent segment;
  final Uint8List _buf;
  int received = 0;
  String? error;

  int get size => segment.length;

  /// Adds one DATA chunk. Chunks must arrive in order with no gaps; [offset]
  /// is the position in the segment.
  void add(int offset, Uint8List bytes) {
    if (error != null) return;
    final at = offset - segment.offset;
    if (at != received) {
      error = 'Data out of order at $offset (expected ${segment.offset + received})';
      return;
    }
    if (at + bytes.length > size) {
      error = 'More data than the piece size';
      return;
    }
    _buf.setRange(at, at + bytes.length, bytes);
    received += bytes.length;
  }

  /// Checks the finished piece against SEGMENT_END. Throws on any mismatch.
  ReceivedPiece finish(SegmentEndEvent end) {
    if (error != null) throw TransferException(error!);
    if (end.stream != segment.stream || end.day != segment.day) {
      throw TransferException('The logger ended a different piece');
    }
    if (received != size || end.end != segment.offset + size) {
      throw TransferException('Got $received of $size bytes');
    }
    final crc = Crc32.of(_buf);
    if (crc != end.crc) {
      throw TransferException('CRC mismatch: logger ${Crc32.hex(end.crc)}, phone ${Crc32.hex(crc)}');
    }
    return ReceivedPiece(segment.stream, segment.day, segment.offset, _buf, crc);
  }
}

class _Waiter {
  _Waiter(this.test, this.completer);
  final bool Function(LoggerEvent) test;
  final Completer<LoggerEvent> completer;
  Timer? timer;
}

/// Speaks the logger's protocol (docs/ble-protocol.md) over a [LoggerTransport].
class LoggerSession {
  LoggerSession(this.transport, {this.stallTimeout = const Duration(seconds: 15)}) {
    _sub = transport.notifications.listen(_onMessage);
    transport.disconnected.then((_) => _fail(TransferException('The logger disconnected')));
  }

  final LoggerTransport transport;
  final Duration stallTimeout;
  late final StreamSubscription<Uint8List> _sub;
  final _waiters = <_Waiter>[];
  DateTime _lastDataAt = DateTime.now();
  void Function(int received, int total)? _onProgress;
  bool _closed = false;
  TransferException? _closedReason;

  int chunkSize = 15;
  int version = 0;
  List<StreamEvent>? _streams;
  List<PersonEvent>? _persons;
  List<ArchiveEvent>? _archives;
  PieceReceiver? _receiver;
  bool _expectSegment = false;

  // A firmware update in progress.
  bool _otaRunning = false;
  int _otaAcked = 0;
  ErrorEvent? _otaError;
  Completer<void>? _otaSignal;

  void _onMessage(Uint8List bytes) {
    final LoggerEvent evt;
    try {
      evt = decodeEvent(bytes);
    } on ProtocolException {
      return; // ignore malformed messages; the CRC catches real damage
    }
    if (evt is DataEvent) {
      final r = _receiver;
      if (r == null) return;
      r.add(evt.offset, evt.bytes);
      _lastDataAt = DateTime.now();
      _onProgress?.call(r.received, r.size);
      return;
    }
    if (evt is OtaAckEvent) {
      _otaAcked = evt.received;
      _lastDataAt = DateTime.now();
      _otaWake();
      return;
    }
    if (evt is ErrorEvent && _otaRunning) {
      _otaError = evt;
      _otaWake(); // and fall through, so a waiter for OTA_END sees it too
    }
    if (evt is SegmentEvent && _expectSegment) {
      _expectSegment = false;
      _receiver = PieceReceiver(evt);
      _lastDataAt = DateTime.now();
    }
    if (evt is StreamEvent && _streams != null) {
      _streams!.add(evt);
      return;
    }
    if (evt is ArchiveEvent && _archives != null) {
      _archives!.add(evt);
      return;
    }
    if (evt is PersonEvent && _persons != null) {
      _persons!.add(evt);
      if (_persons!.length < evt.count) return; // the last one completes the request
    }
    for (final w in List.of(_waiters)) {
      if (w.test(evt)) {
        w.timer?.cancel();
        _waiters.remove(w);
        w.completer.complete(evt);
        return;
      }
    }
  }

  void _fail(TransferException e) {
    _closed = true;
    _closedReason = e;
    _otaWake();
    for (final w in _waiters) {
      w.timer?.cancel();
      if (!w.completer.isCompleted) w.completer.completeError(e);
    }
    _waiters.clear();
  }

  /// Registers interest in the next event matching [test]. Throws straight
  /// away if the link is already down.
  _Waiter _waitFor(bool Function(LoggerEvent) test, Duration timeout, String what) {
    if (_closed) throw _closedReason!;
    final w = _Waiter(test, Completer<LoggerEvent>());
    // Callers may fail before awaiting this (a write error); don't let that
    // surface as an unhandled error.
    w.completer.future.ignore();
    if (timeout > Duration.zero) {
      w.timer = Timer(timeout, () {
        _waiters.remove(w);
        if (!w.completer.isCompleted) {
          w.completer.completeError(TransferException('Timed out waiting for $what'));
        }
      });
    }
    _waiters.add(w);
    return w;
  }

  void _dropWaiters() {
    for (final w in _waiters) {
      w.timer?.cancel();
    }
    _waiters.clear();
  }

  Future<void> _send(Uint8List b) async {
    if (_closed) throw _closedReason!;
    try {
      await transport.write(b);
    } catch (e) {
      if (_closed) throw _closedReason!;
      throw TransferException('Couldn\'t send to the logger: $e');
    }
  }

  /// Sends [cmd] and waits for the first reply matching [test] or an ERROR.
  Future<LoggerEvent> _request(
      Uint8List cmd, bool Function(LoggerEvent) test, Duration timeout, String what) async {
    final w = _waitFor((e) => test(e) || e is ErrorEvent, timeout, what);
    try {
      await _send(cmd);
    } catch (_) {
      w.timer?.cancel();
      _waiters.remove(w);
      rethrow;
    }
    final e = await w.completer.future;
    if (e is ErrorEvent) _throwError(e);
    return e;
  }

  static Never _throwError(ErrorEvent e) => throw TransferException(e.message,
      retryable: e.code == 4 || e.code == 6 || e.code == 7, loggerError: e.code);

  /// Says hello with this phone's id. Throws if the logger is older than v5.
  Future<HelloEvent> hello(Uint8List phoneId) async {
    final h = await _request(encodeHello(phoneId), (e) => e is HelloEvent, const Duration(seconds: 5),
        'the logger to say hello') as HelloEvent;
    version = h.version;
    chunkSize = h.chunk;
    if (h.version < protocolVersion) {
      throw TransferException(
          'The logger\'s firmware is too old for this app (protocol ${h.version}, needs $protocolVersion). '
          'Update the logger first.',
          retryable: false);
    }
    return h;
  }

  /// What the logger has for each stream, and how much this phone is missing.
  Future<List<StreamEvent>> status() async {
    _streams = [];
    try {
      await _request(encodeStatus(), (e) => e is StatusEndEvent, const Duration(seconds: 15), 'the logger\'s status');
      return List.of(_streams!);
    } finally {
      _streams = null;
    }
  }

  /// Files the logger couldn't read off its card in the sync that just finished.
  int unreadFiles = 0;

  /// Asks for the next piece. Returns null when this phone has everything.
  Future<ReceivedPiece?> syncPiece({void Function(int received, int total)? onProgress}) async {
    Timer? watchdog;
    try {
      // The logger may scan its card first: allow a while for the first reply.
      final first = _waitFor((e) => e is SegmentEvent || e is SyncDoneEvent || e is ErrorEvent,
          const Duration(seconds: 20), 'the logger to start sending').completer.future;
      // Listen for the end before asking, so a tiny piece can't finish first.
      final end = _waitFor((e) => e is SegmentEndEvent || e is ErrorEvent, Duration.zero, 'SEGMENT_END')
          .completer
          .future;
      // _onMessage sets up the receiver the moment SEGMENT arrives, before any DATA.
      _expectSegment = true;
      _onProgress = onProgress;
      _lastDataAt = DateTime.now();
      await _send(encodeSync());
      final f = await first;
      if (f is ErrorEvent) _throwError(f);
      if (f is SyncDoneEvent) {
        unreadFiles = f.unread;
        _dropWaiters();
        return null;
      }
      final seg = f as SegmentEvent;
      onProgress?.call(_receiver?.received ?? 0, seg.length);

      final stalled = Completer<LoggerEvent>();
      watchdog = Timer.periodic(const Duration(seconds: 1), (_) {
        if (DateTime.now().difference(_lastDataAt) > stallTimeout && !stalled.isCompleted) {
          stalled.completeError(TransferException('The transfer stalled'));
        }
      });
      final e = await Future.any([end, stalled.future]);
      if (e is ErrorEvent) _throwError(e);
      return _receiver!.finish(e as SegmentEndEvent);
    } catch (e) {
      // Stop the logger sending, and drop the waiters for this piece.
      _dropWaiters();
      if (!_closed) {
        try {
          await transport.write(encodeAbort());
        } catch (_) {}
      }
      rethrow;
    } finally {
      watchdog?.cancel();
      _expectSegment = false;
      _receiver = null;
      _onProgress = null;
    }
  }

  /// Tells the logger [piece] is checked and saved, so it records it in this
  /// phone's upload log.
  Future<void> ack(ReceivedPiece piece) async {
    await _request(
        encodeAck(piece.stream, piece.day, piece.end, piece.crc),
        (e) => e is AckedEvent && e.stream == piece.stream && e.day == piece.day && e.end == piece.end,
        const Duration(seconds: 15),
        'the logger to record the data');
  }

  /// Makes the logger send these days again at the next sync.
  Future<int> fetch(Set<LogStream> streams, int fromDay, int toDay) async {
    final e = await _request(encodeFetch(streams, fromDay, toDay), (e) => e is FetchedEvent,
        const Duration(seconds: 15), 'the logger to reset its upload log') as FetchedEvent;
    return e.segments;
  }

  Future<InfoEvent> info() async =>
      await _request(encodeInfo(), (e) => e is InfoEvent, const Duration(seconds: 10), 'the logger\'s info')
          as InfoEvent;

  /// Who is on each button.
  Future<List<PersonEvent>> anglers() => _collectPersons(encodeGetAnglers(), 'the anglers');

  /// Sets who is on each button, in button order, and returns the logger's
  /// list afterwards (with the ids it gave anyone new). Each entry is
  /// (person id or 0, name, colour).
  Future<List<PersonEvent>> setAnglers(List<(int, String, int)> people) async {
    if (people.isEmpty || people.length > maxAnglers) throw ArgumentError('1 to $maxAnglers anglers');
    final n = people.length;
    _persons = [];
    try {
      final w = _waitFor((e) => e is PersonEvent || e is ErrorEvent, const Duration(seconds: 15),
          'the logger to save the anglers');
      for (var i = 0; i < n; i++) {
        final (id, name, colour) = people[i];
        await _send(encodeSetPerson(i, n, colour, id, name));
        // A bad entry is refused straight away; don't send the rest.
        if (w.completer.isCompleted) break;
      }
      final e = await w.completer.future;
      if (e is ErrorEvent) _throwError(e);
      return List.of(_persons!)..sort((a, b) => a.index.compareTo(b.index));
    } finally {
      _persons = null;
    }
  }

  Future<List<PersonEvent>> _collectPersons(Uint8List cmd, String what) async {
    _persons = [];
    try {
      await _request(cmd, (e) => e is PersonEvent, const Duration(seconds: 10), what);
      return List.of(_persons!)..sort((a, b) => a.index.compareTo(b.index));
    } finally {
      _persons = null;
    }
  }

  /// The logger's home geofence.
  Future<HomeEvent> home() async => await _request(
      encodeGetHome(), (e) => e is HomeEvent, const Duration(seconds: 10), 'the logger\'s home') as HomeEvent;

  /// Sets the logger's home geofence, or clears it with [radiusM] 0.
  Future<HomeEvent> setHome(double lat, double lon, int radiusM) async => await _request(
      encodeSetHome(lat, lon, radiusM), (e) => e is HomeEvent, const Duration(seconds: 10),
      'the logger to save the home') as HomeEvent;

  /// Turns the logger's demo mode on or off.
  Future<DemoEvent> setDemo(bool on) async => await _request(
      encodeSetDemo(on), (e) => e is DemoEvent, const Duration(seconds: 10),
      'the logger to switch demo mode') as DemoEvent;

  /// The GPS module's features, and what the chip said about them.
  Future<GpsEvent> gps() async => await _request(
      encodeGetGps(), (e) => e is GpsEvent, const Duration(seconds: 10), 'the GPS settings') as GpsEvent;

  /// Sets the GPS module's features. The logger answers before the chip does:
  /// ask [gps] again until it's no longer checking.
  Future<GpsEvent> setGps(GpsFeatures f) async => await _request(
      encodeSetGps(f), (e) => e is GpsEvent, const Duration(seconds: 10),
      'the logger to take the GPS settings') as GpsEvent;

  /// The logger's screen levels, after setting them to [to] if it's given.
  Future<ScreenLevels> screen([ScreenLevels? to]) async => (await _request(
          to == null ? encodeGetScreen() : encodeSetScreen(to),
          (e) => e is ScreenEvent,
          const Duration(seconds: 10),
          'the screen levels') as ScreenEvent)
      .levels;

  /// Archives what was logged before [from] (null for everything) on the
  /// logger's card, and starts its trip from zero if it began before then.
  Future<FreshEvent> startFresh([DateTime? from]) async => await _request(
      encodeStartFresh(from), (e) => e is FreshEvent, const Duration(seconds: 90),
      'the logger to start fresh') as FreshEvent;

  /// What Start fresh has put away on the logger's card.
  Future<List<ArchiveEvent>> archives() async {
    final got = _archives = [];
    try {
      await _request(
          encodeArchives(), (e) => e is ArchivesEndEvent, const Duration(seconds: 30), 'the logger\'s archives');
      return got;
    } finally {
      _archives = null;
    }
  }

  /// From here until the next [hello], [status], [syncPiece] and [ack] are
  /// about the archive [name], for [streams] from [fromDay] to [toDay] (YYYYMMDD, UTC).
  Future<void> openArchive(String name, int fromDay, int toDay, Set<LogStream> streams) async {
    await _request(encodeOpenArchive(name, fromDay, toDay, streams), (e) => e is ArchiveOpenEvent,
        const Duration(seconds: 15), 'the logger to open the archive');
  }

  // ---- Firmware updates (docs/ble-protocol.md, "Firmware updates") ----

  /// The running firmware's build, version and last update result.
  Future<FwInfoEvent> fwInfo() async => await _request(
          encodeFwInfo(), (e) => e is FwInfoEvent, const Duration(seconds: 10), 'the logger\'s firmware info')
      as FwInfoEvent;

  /// Sends [image] (build [build], signed with [signature]) to the logger.
  /// Returns once the logger has checked and installed it (OTA_DONE); the
  /// logger then restarts into it, so the link drops a moment later.
  /// [allowOlder] lets it take a build no newer than its own: a rollback.
  Future<void> updateFirmware(Uint8List image, int build, Uint8List signature,
      {bool allowOlder = false, void Function(int sent, int total)? onProgress}) async {
    final ready = await _request(encodeOtaBegin(image.length, build, allowOlder: allowOlder),
        (e) => e is OtaReadyEvent, const Duration(seconds: 15), 'the logger to get ready for the update') as OtaReadyEvent;
    final chunk = ready.chunk.clamp(1, 512);
    final window = max(ready.window, chunk);
    _otaRunning = true;
    _otaAcked = 0;
    _otaError = null;
    _lastDataAt = DateTime.now();
    try {
      var sent = 0;
      onProgress?.call(0, image.length);
      while (sent < image.length) {
        final n = min(chunk, image.length - sent);
        // Stay within the window: at most `window` bytes the logger hasn't acknowledged.
        while (sent + n - _otaAcked > window) {
          await _otaWait();
        }
        _otaCheck();
        try {
          await transport.writeFast(encodeOtaData(sent, Uint8List.sublistView(image, sent, sent + n)));
        } catch (e) {
          if (_closed) throw _closedReason!;
          throw TransferException('Couldn\'t send to the logger: $e');
        }
        sent += n;
        onProgress?.call(sent, image.length);
      }
      while (_otaAcked < image.length) {
        await _otaWait();
      }
      _otaCheck();
      await _request(encodeOtaEnd(signature), (e) => e is OtaDoneEvent, const Duration(seconds: 30),
          'the logger to check and install the update');
    } catch (e) {
      if (!_closed) {
        try {
          await transport.write(encodeAbort());
        } catch (_) {}
      }
      rethrow;
    } finally {
      _otaRunning = false;
    }
  }

  void _otaWake() {
    final c = _otaSignal;
    _otaSignal = null;
    if (c != null && !c.isCompleted) c.complete();
  }

  void _otaCheck() {
    if (_closed) throw _closedReason!;
    final e = _otaError;
    if (e != null) _throwError(e);
  }

  /// Waits for the next OTA_ACK or ERROR, or fails if nothing comes for [stallTimeout].
  Future<void> _otaWait() async {
    _otaCheck();
    final c = _otaSignal = Completer<void>();
    final t = Timer(stallTimeout, () {
      if (!c.isCompleted) c.completeError(TransferException('The update stalled'));
    });
    try {
      await c.future;
    } finally {
      t.cancel();
    }
    _otaCheck();
  }

  void dispose() {
    _sub.cancel();
    _fail(TransferException('Closed', retryable: false));
  }
}
