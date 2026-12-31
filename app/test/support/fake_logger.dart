import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:catch_log/ble/protocol.dart';
import 'package:catch_log/core/crc32.dart';
import 'package:catch_log/core/streams.dart';
import 'package:catch_log/sync/logger_session.dart';

/// A segment's key: (stream, day).
typedef SegKey = (LogStream, int);

/// A row as the logger writes it: the fields, a comma and the check.
String sealRow(String fields) => '$fields,${crc16(fields).toRadixString(16).toUpperCase().padLeft(4, '0')}\n';

const trackHeader =
    'time_utc,lat,lon,alt_m,speed_kmh,course_deg,hdop,sats_tracked,sats_visible,fix_quality,fix_mode,check\n';
const eventsHeader = 'time_utc,boot,uptime_ms,type,button,person_id,name,lat,lon,fix_age_s,detail,check\n';
const powerHeader = 'time_utc,boot,uptime_ms,battery_mv,source,mode,backlight_pct,check\n';

/// A pretend logger implementing docs/ble-protocol.md for tests: version 5, or 6 for one that
/// goes on [recording] while the phone is connected.
class FakeLogger implements LoggerTransport {
  FakeLogger({this.chunk = 239, this.version = protocolVersion, this.maxPiece = 64 * 1024, this.boot = 42});

  /// Version 6: what's logged meanwhile, run after each command. As on the real
  /// one, a sync only covers what was there when it began.
  void Function(FakeLogger)? recording;
  Map<SegKey, int>? _listed;

  final int chunk;
  final int version;
  final int maxPiece;
  final int boot;
  bool clockSet = true;

  /// Each day file's bytes.
  final Map<SegKey, List<int>> segments = {};

  /// Each phone's upload log: bytes acknowledged per segment.
  final Map<String, Map<SegKey, int>> acked = {};

  /// Who is on each button: (person id, name, colour).
  List<(int, String, int)> anglers = [(1, 'Jase', 0), (2, 'Matt', 1)];
  int nextId = 3;

  /// Fault injection.
  int? dropChunkAt; // skip the DATA message at this segment offset (once)
  int? corruptByteAt; // flip a byte at this segment offset in the data sent (once)
  int? disconnectAfterBytes; // drop the link after sending this many data bytes in total
  bool refuseNextAck = false; // answer the next ACK with ERROR 7

  /// Start fresh: false for firmware from before it (ERROR 1). Where the logs went.
  bool supportsFresh = true;
  String? archived;

  /// Firmware from before 2026-12-28 archives everything, whatever the time
  /// sent, and can't read its archives back.
  bool freshFrom = true;

  /// What Start fresh put away, by folder name.
  final Map<String, Map<SegKey, List<int>>> archives = {};
  ({String name, int from, int to, int streams})? _open;
  Map<SegKey, int> _openAcked = {};

  /// On a trip now (HOME's away).
  bool away = false;

  /// The GPS module's features: false for firmware from before them (ERROR 1).
  bool supportsScreen = true;
  List<int> screen = [90, 10]; // bright, dim

  bool supportsGps = true;
  int gpsFlags = 0;
  int gpsChecks = 2; // how many GET_GPS after a change still say "checking"
  int gpsSouthPanState = 2;
  int _gpsLeft = 0;

  void _sendGps() {
    final s = _gpsLeft > 0 ? 1 : 2;
    _emit([Evt.gps, gpsFlags, s, _gpsLeft > 0 ? 1 : gpsSouthPanState, s, 1, 9, ...ascii.encode('00070000')]);
  }

  /// Firmware updates.
  int fwBuild = 100;
  bool keyReady = true;
  bool batteryOk = true;
  int otaMaxSize = 3 * 1024 * 1024;
  int otaWindow = 4096;
  int otaResult = 0;
  Uint8List goodSignature = Uint8List.fromList([0x30, 0x44, 1, 2, 3]);
  int? otaFailAt; // ERROR 24 when data reaches this offset (once)
  int? otaDisconnectAt; // drop the link when data reaches this offset
  bool otaAckSilently = false; // never send OTA_ACK (to test the stall timeout)
  Uint8List? installed; // the image of the last update that checked out
  int otaWrites = 0;
  int otaFastWrites = 0;
  BytesBuilder? _ota;
  int _otaSize = 0, _otaBuild = 0, _otaAcked = 0;

  final _tx = StreamController<Uint8List>.broadcast();
  final _disconnected = Completer<void>();
  final sent = <int>[]; // opcodes received, for assertions
  String? _phone;
  SegKey? _lastKey;
  int _lastEnd = 0, _lastCrc = 0;
  bool _haveLast = false;
  int _bytesSent = 0;
  final List<(int, String, int)> _staged = [];

  void addRows(LogStream s, int day, Iterable<String> rows) {
    final seg = segments.putIfAbsent((s, day), () => <int>[]);
    if (seg.isEmpty) {
      seg.addAll(ascii.encode(switch (s) {
        LogStream.track => trackHeader,
        LogStream.events => eventsHeader,
        LogStream.power => powerHeader,
      }));
    }
    for (final r in rows) {
      seg.addAll(latin1.encode(sealRow(r)));
    }
  }

  @override
  Stream<Uint8List> get notifications => _tx.stream;

  @override
  Future<void> get disconnected => _disconnected.future;

  /// The count SYNC_DONE carries; null is older firmware, which sends none.
  int? unread;

  void disconnect() {
    if (!_disconnected.isCompleted) _disconnected.complete();
  }

  void _emit(List<int> b) => scheduleMicrotask(() {
        if (!_disconnected.isCompleted) _tx.add(Uint8List.fromList(b));
      });

  List<int> _u32(int v) => (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List();
  List<int> _u16(int v) => (ByteData(2)..setUint16(0, v, Endian.little)).buffer.asUint8List();
  int _g32(Uint8List b, int at) => ByteData.sublistView(b).getUint32(at, Endian.little);

  void _error(int code, String text) => _emit([Evt.error, code, ...ascii.encode(text)]);

  List<SegKey> _order() {
    final keys = _segs.keys.toList();
    keys.sort((a, b) => a.$2 != b.$2 ? a.$2.compareTo(b.$2) : a.$1.code.compareTo(b.$1.code));
    return keys;
  }

  Map<SegKey, int> get _log => _open != null ? _openAcked : acked.putIfAbsent(_phone ?? '', () => {});

  /// The files STATUS and SYNC are about: the logger's, or an open archive's.
  Map<SegKey, List<int>> get _segs {
    final o = _open;
    if (o == null) return segments;
    return {
      for (final MapEntry(key: k, value: v) in archives[o.name]!.entries)
        if (o.streams & (1 << k.$1.code) != 0 && (k.$2 == 0 || k.$2 >= o.from && k.$2 <= o.to)) k: v,
    };
  }

  /// The rows of [file] logged from [iso] on, as src/log_split.h keeps them.
  static List<int> _from(List<int> file, String iso) {
    final lines = latin1.decode(file).split('\n');
    final at = lines.indexWhere((l) => l.startsWith('20') && l.compareTo(iso) >= 0);
    return at < 0 ? [] : latin1.encode([lines.first, ...lines.sublist(at)].join('\n'));
  }

  void _sendPersons() {
    for (final (i, (id, name, colour)) in anglers.indexed) {
      _emit([Evt.person, i, anglers.length, 2, colour, ..._u16(0), ..._u16(id), ...ascii.encode(name)]);
    }
  }

  @override
  Future<void> writeFast(Uint8List data) {
    otaFastWrites++;
    return write(data);
  }

  @override
  Future<void> write(Uint8List data) async {
    if (_disconnected.isCompleted) throw StateError('not connected');
    final op = data[0];
    sent.add(op);
    if (op == Cmd.hello || op == Cmd.status) _listed = null;
    scheduleMicrotask(() => recording?.call(this));
    if (version < 5 && op != Cmd.hello) return _error(1, 'Unknown command');
    switch (op) {
      case Cmd.hello:
        _open = null;
        final id = data.sublist(1);
        _phone = id.length == 16 && id.any((b) => b != 0)
            ? id.map((b) => b.toRadixString(16).padLeft(2, '0')).join()
            : null;
        _emit([Evt.hello, version, ..._u16(chunk), ..._u32(boot), clockSet ? 1 : 0]);
      case Cmd.status:
        for (final s in LogStream.values) {
          final segments = _segs;
          final keys = segments.keys.where((k) => k.$1 == s).toList();
          final days = keys.map((k) => k.$2).where((d) => d != 0).toList()..sort();
          final total = keys.fold(0, (a, k) => a + segments[k]!.length);
          final unsynced =
              _phone == null ? 0 : keys.fold(0, (a, k) => a + segments[k]!.length - (_log[k] ?? 0));
          _emit([
            Evt.stream,
            s.code,
            ..._u32(days.isEmpty ? 0 : days.first),
            ..._u32(days.isEmpty ? 0 : days.last),
            ..._u16(keys.length),
            ..._u32(total),
            ..._u32(unsynced),
          ]);
        }
        _emit([Evt.statusEnd]);
      case Cmd.sync:
        if (_phone == null) return _error(12, 'Send HELLO with a phone id first');
        final listed = _listed ??= {for (final k in _order()) k: _segs[k]!.length};
        for (final k in _order()) {
          final seg = version < 6 ? _segs[k]! : _segs[k]!.sublist(0, listed[k] ?? 0);
          final from = _log[k] ?? 0;
          if (from >= seg.length) continue;
          var len = seg.length - from;
          if (len > maxPiece) len = maxPiece;
          _emit([Evt.segment, k.$1.code, ..._u32(k.$2), ..._u32(from), ..._u32(len)]);
          final bytes = Uint8List.fromList(seg.sublist(from, from + len));
          final crc = Crc32.of(bytes);
          for (var at = 0; at < len; at += chunk) {
            final n = at + chunk > len ? len - at : chunk;
            final off = from + at;
            if (dropChunkAt == off) {
              dropChunkAt = null;
              continue;
            }
            final piece = bytes.sublist(at, at + n);
            final c = corruptByteAt;
            if (c != null && c >= off && c < off + n) {
              piece[c - off] ^= 0xFF;
              corruptByteAt = null;
            }
            _emit([Evt.data, ..._u32(off), ...piece]);
            _bytesSent += n;
            final d = disconnectAfterBytes;
            if (d != null && _bytesSent >= d) {
              scheduleMicrotask(disconnect);
              return;
            }
          }
          _emit([Evt.segmentEnd, k.$1.code, ..._u32(k.$2), ..._u32(from + len), ..._u32(crc)]);
          _lastKey = k;
          _lastEnd = from + len;
          _lastCrc = crc;
          _haveLast = true;
          return;
        }
        _listed = null;
        _emit([Evt.syncDone, ?unread]);
      case Cmd.ack:
        if (data.length < 14) return _error(9, 'short');
        if (_phone == null) return _error(12, 'no phone id');
        final k = (LogStream.fromCode(data[1])!, _g32(data, 2));
        final end = _g32(data, 6), crc = _g32(data, 10);
        if (!_haveLast || k != _lastKey || end != _lastEnd) return _error(13, 'not the piece just sent');
        if (refuseNextAck || crc != _lastCrc) {
          refuseNextAck = false;
          return _error(7, 'CRC mismatch');
        }
        _log[k] = end;
        _haveLast = false;
        _emit([Evt.acked, k.$1.code, ..._u32(k.$2), ..._u32(end)]);
      case Cmd.fetch:
        if (_phone == null) return _error(12, 'no phone id');
        final mask = data[1], from = _g32(data, 2), to = _g32(data, 6);
        var n = 0;
        for (final k in segments.keys) {
          if (mask & (1 << k.$1.code) == 0 || k.$2 < from || k.$2 > to) continue;
          if (_log.remove(k) != null) n++;
        }
        _haveLast = false;
        _emit([Evt.fetched, ..._u16(n)]);
      case Cmd.getAnglers:
        _sendPersons();
      case Cmd.setPerson:
        final index = data[1], count = data[2], colour = data[3];
        final id = ByteData.sublistView(data).getUint16(4, Endian.little);
        final name = ascii.decode(data.sublist(6));
        if (index == 0) _staged.clear();
        if (index != _staged.length || !validAnglerName(name) || colour > 5) {
          _staged.clear();
          return _error(11, 'Bad anglers');
        }
        _staged.add((id, name, colour));
        if (_staged.length < count) return;
        final names = _staged.map((e) => e.$2.toLowerCase()).toSet();
        if (names.length != _staged.length) {
          _staged.clear();
          return _error(11, 'Two anglers with the same name');
        }
        anglers = [
          for (final (id, name, colour) in _staged)
            (
              id != 0
                  ? id
                  : anglers.where((a) => a.$2.toLowerCase() == name.toLowerCase()).map((a) => a.$1).firstOrNull ??
                      nextId++,
              name,
              colour
            ),
        ];
        _staged.clear();
        _sendPersons();
      case Cmd.info:
        _emit([Evt.info, ..._u32(14902), ..._u32(14868), ..._u32(boot), 2, ...ascii.encode('a0e22d2')]);
      case Cmd.abort:
        _ota = null;
      case Cmd.fwInfo:
        _emit([Evt.fwInfo, ..._u32(fwBuild), ..._u32(otaMaxSize), 0, otaResult, keyReady ? 1 : 0, ...ascii.encode('9e2fd91')]);
      case Cmd.otaBegin:
        final size = _g32(data, 1), build = _g32(data, 5), older = data[9] & 1 != 0;
        if (!keyReady) return _error(27, 'Updates not set up (no key)');
        if (!batteryOk) return _error(20, 'Battery too low to update');
        if (build <= fwBuild && !older) return _error(22, 'Not newer than this firmware');
        if (size == 0 || size > otaMaxSize) return _error(21, 'Firmware too big');
        _ota = BytesBuilder();
        _otaSize = size;
        _otaBuild = build;
        _otaAcked = 0;
        _emit([Evt.otaReady, ..._u16(chunk), ..._u16(otaWindow)]);
      case Cmd.otaData:
        otaWrites++;
        final ota = _ota;
        if (ota == null) return _error(28, 'No update in progress');
        final offset = _g32(data, 1);
        final bytes = data.sublist(5);
        if (otaDisconnectAt != null && offset + bytes.length > otaDisconnectAt!) {
          otaDisconnectAt = null;
          _ota = null;
          return disconnect();
        }
        if (otaFailAt != null && offset + bytes.length > otaFailAt!) {
          otaFailAt = null;
          _ota = null;
          return _error(24, 'Flash write failed');
        }
        if (offset != ota.length || offset + bytes.length > _otaSize) {
          _ota = null;
          return _error(23, 'Data out of order');
        }
        // The logger's command queue holds a window's worth; more means the phone ignored it.
        if (offset + bytes.length - _otaAcked > otaWindow) {
          _ota = null;
          return _error(23, 'Window overrun');
        }
        ota.add(bytes);
        if (!otaAckSilently && (ota.length - _otaAcked >= 2048 || ota.length == _otaSize)) {
          _otaAcked = ota.length;
          _emit([Evt.otaAck, ..._u32(_otaAcked)]);
        }
      case Cmd.screen:
        if (!supportsScreen) return _error(1, 'Unknown command');
        if (data.length == 2) return _error(9, 'SCREEN needs both levels');
        if (data.length > 2) {
          if (data[1] < 30 || data[1] > 100 || data[2] > 30) return _error(18, 'Screen level out of range');
          screen = [data[1], data[2]];
        }
        _emit([Evt.screen, ...screen]);
      case Cmd.getGps:
        if (!supportsGps) return _error(1, 'Unknown command');
        if (_gpsLeft > 0) _gpsLeft--;
        _sendGps();
      case Cmd.setGps:
        if (!supportsGps) return _error(1, 'Unknown command');
        if (data[1] & 6 == 6) return _error(16, 'SouthPAN or power save, not both');
        gpsFlags = data[1];
        _gpsLeft = gpsChecks;
        _sendGps();
      case Cmd.startFresh:
        if (!supportsFresh) return _error(1, 'Unknown command');
        if (ascii.decode(data.sublist(1, 6), allowInvalid: true) != 'FRESH') return _error(15, 'START_FRESH needs FRESH');
        final old = archives['20261210-004512${archives.isEmpty ? '' : '-${archives.length + 1}'}'] = Map.of(segments);
        segments.clear();
        acked.clear();
        if (freshFrom && data.length >= 10) {
          final iso = '${DateTime.fromMillisecondsSinceEpoch(_g32(data, 6) * 1000, isUtc: true).toIso8601String().substring(0, 19)}Z';
          for (final MapEntry(key: k, value: v) in old.entries) {
            final rows = k.$2 == 0 ? const <int>[] : _from(v, iso);
            if (rows.isNotEmpty) segments[k] = List.of(rows);
          }
        }
        archived = '/archive/20261210-004512';
        _emit([Evt.fresh, ...ascii.encode(archived!)]);
      case Cmd.getHome:
        _emit([Evt.home, 1, ..._u32(0), ..._u32(0), ..._u16(100), away ? 1 : 0]);
      case Cmd.archives:
        if (!freshFrom) return _error(1, 'Unknown command');
        for (final MapEntry(key: name, value: files) in archives.entries) {
          final days = [for (final k in files.keys) if (k.$1 == LogStream.track && k.$2 != 0) k.$2]..sort();
          _emit([
            Evt.archive,
            ..._u32(days.firstOrNull ?? 0),
            ..._u32(days.lastOrNull ?? 0),
            ..._u32(files.values.fold(0, (a, f) => a + f.length)),
            ...ascii.encode(name),
          ]);
        }
        _emit([Evt.archivesEnd]);
      case Cmd.openArchive:
        final name = ascii.decode(data.sublist(10));
        if (!archives.containsKey(name)) return _error(17, 'No such archive');
        _open = (name: name, from: _g32(data, 1), to: _g32(data, 5), streams: data[9]);
        _openAcked = {};
        _haveLast = false;
        _emit([Evt.archiveOpen]);
      case Cmd.otaEnd:
        final ota = _ota;
        if (ota == null) return _error(28, 'No update in progress');
        if (ota.length != _otaSize) return _error(29, 'Update incomplete');
        final sig = data.sublist(1);
        _ota = null;
        if (sig.length != goodSignature.length || sig.indexed.any((x) => goodSignature[x.$1] != x.$2)) return _error(25, 'Signature check failed');
        installed = ota.toBytes();
        fwBuild = _otaBuild;
        _emit([Evt.otaDone]);
      default:
        _error(1, 'Unknown command');
    }
  }
}
