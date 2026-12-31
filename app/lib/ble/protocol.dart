/// The logger's Bluetooth LE sync protocol, version 5.
/// See `docs/ble-protocol.md` in the repo root.
library;

import 'dart:convert';
import 'dart:typed_data';

const String serviceUuid = '1f5f0001-56c8-49fb-9d0c-055269d0a2e3';
const String rxCharUuid = '1f5f0002-56c8-49fb-9d0c-055269d0a2e3'; // phone -> logger
const String txCharUuid = '1f5f0003-56c8-49fb-9d0c-055269d0a2e3'; // logger -> phone
const String advertisedName = 'GPS Logger';

/// The protocol version the app speaks. Loggers on 1–4 can't sync with it:
/// their firmware needs updating.
const int protocolVersion = 5;

/// From this version the logger can always be found, and goes on recording while
/// a phone is connected. Before it, the logger had to be put in Transfer mode,
/// where it records nothing.
const int recordsWhileConnectedVersion = 6;

/// The data streams, by their number on the wire.
enum LogStream {
  track(0),
  events(1),
  power(2);

  const LogStream(this.code);
  final int code;

  static LogStream? fromCode(int c) => c >= 0 && c < values.length ? values[c] : null;
}

abstract final class Cmd {
  static const hello = 0x01;
  static const abort = 0x05;
  static const getAnglers = 0x09;
  static const status = 0x10;
  static const sync = 0x11;
  static const ack = 0x12;
  static const fetch = 0x13;
  static const info = 0x14;
  static const setPerson = 0x15;
  static const getHome = 0x16;
  static const setHome = 0x17;
  static const getDemo = 0x18;
  static const setDemo = 0x19;
  static const startFresh = 0x1A;
  static const getGps = 0x1B;
  static const setGps = 0x1C;
  static const archives = 0x1D;
  static const openArchive = 0x1E;
  static const screen = 0x1F;
  static const fwInfo = 0x20;
  static const otaBegin = 0x21;
  static const otaData = 0x22;
  static const otaEnd = 0x23;
}

abstract final class Evt {
  static const hello = 0x81;
  static const stream = 0x8A;
  static const statusEnd = 0x8B;
  static const segment = 0x8C;
  static const segmentEnd = 0x8D;
  static const syncDone = 0x8E;
  static const acked = 0x8F;
  static const data = 0x90;
  static const fetched = 0x91;
  static const info = 0x92;
  static const person = 0x93;
  static const fwInfo = 0x94;
  static const otaReady = 0x95;
  static const otaAck = 0x96;
  static const otaDone = 0x97;
  static const home = 0x98;
  static const demo = 0x99;
  static const fresh = 0x9A;
  static const gps = 0x9B;
  static const archive = 0x9C;
  static const archivesEnd = 0x9D;
  static const screen = 0x9F;
  static const archiveOpen = 0x9E;
  static const error = 0xEE;
}

/// The logger's angler colours, by number (docs/ble-protocol.md, "Anglers").
const List<int> loggerColours = [0xFF2196F3, 0xFFFF5722, 0xFF4CAF50, 0xFF9C27B0, 0xFF009688, 0xFFE91E63];
const List<String> loggerColourNames = ['blue', 'orange', 'green', 'purple', 'teal', 'pink'];

/// The most anglers the logger knows, and the longest name.
const int maxAnglers = 4;
const int maxNameLength = 12;

/// Whether the logger accepts [name]: 1–12 letters, digits, spaces, `-`, `.`
/// and `'`, with no space at either end.
bool validAnglerName(String name) =>
    name.isNotEmpty &&
    name.length <= maxNameLength &&
    name.trim() == name &&
    RegExp(r"^[A-Za-z0-9 .'\-]+$").hasMatch(name);

/// Error codes from the logger, with wording for people.
String describeLoggerError(int code, String text) {
  switch (code) {
    case 1:
      return 'The logger doesn\'t know that command (its firmware may be older than this app)';
    case 4:
      return 'The logger is busy sending';
    case 5:
      return 'The logger can\'t read or write its SD card';
    case 6:
      return 'The logger hit a read error on its SD card';
    case 7:
      return 'The data was damaged on the way, so the logger will send it again';
    case 9:
      return 'The logger got a message that was too short';
    case 11:
      return 'The logger refused the anglers (a bad name, or two the same)';
    case 12:
      return 'The logger didn\'t get this phone\'s id';
    case 13:
      return 'The logger was expecting a different acknowledgement';
    case 14:
      return 'The logger refused the home (not a real place, or the radius isn\'t 20 to 5000 m)';
    case 16:
      return 'The logger refused the GPS settings (SouthPAN and power save can\'t both be on)';
    case 17:
      return 'That archive isn\'t on the logger\'s card any more';
    case 20:
      return 'The logger\'s battery is too low to update. Charge it or plug it into USB';
    case 21:
      return 'This firmware is too big for the logger';
    case 22:
      return 'The logger already has this firmware or a newer one';
    case 23:
      return 'The update data arrived out of order. Try again';
    case 24:
      return 'The logger couldn\'t write its flash. Try again';
    case 25:
      return 'The logger rejected the firmware\'s signature';
    case 26:
      return 'The logger says this isn\'t a valid firmware image';
    case 27:
      return 'The logger\'s firmware has no update key, so it can only be updated by cable';
    case 28:
      return 'The logger wasn\'t expecting update data';
    case 29:
      return 'The update was cut short. Try again';
    default:
      return text.isNotEmpty ? text : 'Logger error $code';
  }
}

// ---- Commands ----

Uint8List encodeHello(Uint8List phoneId) {
  if (phoneId.length != 16) throw ArgumentError('phone id must be 16 bytes');
  return Uint8List.fromList([Cmd.hello, ...phoneId]);
}

Uint8List encodeAbort() => Uint8List.fromList([Cmd.abort]);
Uint8List encodeGetAnglers() => Uint8List.fromList([Cmd.getAnglers]);
Uint8List encodeStatus() => Uint8List.fromList([Cmd.status]);
Uint8List encodeSync() => Uint8List.fromList([Cmd.sync]);
Uint8List encodeInfo() => Uint8List.fromList([Cmd.info]);

Uint8List encodeAck(LogStream stream, int day, int end, int crc) {
  final b = Uint8List(14);
  final d = ByteData.sublistView(b);
  b[0] = Cmd.ack;
  b[1] = stream.code;
  d.setUint32(2, day, Endian.little);
  d.setUint32(6, end, Endian.little);
  d.setUint32(10, crc, Endian.little);
  return b;
}

/// FETCH: forget this phone's acknowledgements for [streams] between the two
/// days (inclusive; [fromDay] 0 includes the undated rows).
Uint8List encodeFetch(Set<LogStream> streams, int fromDay, int toDay) {
  final b = Uint8List(10);
  final d = ByteData.sublistView(b);
  b[0] = Cmd.fetch;
  b[1] = streams.fold(0, (m, s) => m | (1 << s.code));
  d.setUint32(2, fromDay, Endian.little);
  d.setUint32(6, toDay, Endian.little);
  return b;
}

/// SET_PERSON for angler [index] of [count]. [personId] 0 lets the logger
/// keep the id of a current angler with this name, or assign a new one.
Uint8List encodeSetPerson(int index, int count, int colour, int personId, String name) {
  final n = ascii.encode(name);
  final b = Uint8List(6 + n.length);
  b[0] = Cmd.setPerson;
  b[1] = index;
  b[2] = count;
  b[3] = colour;
  ByteData.sublistView(b).setUint16(4, personId, Endian.little);
  b.setRange(6, b.length, n);
  return b;
}

Uint8List encodeFwInfo() => Uint8List.fromList([Cmd.fwInfo]);
Uint8List encodeGetHome() => Uint8List.fromList([Cmd.getHome]);

/// SET_HOME: the home geofence's centre and radius. A radius of 0 clears it.
Uint8List encodeSetHome(double lat, double lon, int radiusM) {
  final b = Uint8List(11);
  b[0] = Cmd.setHome;
  final d = ByteData.sublistView(b);
  d.setInt32(1, (lat * 1e7).round(), Endian.little);
  d.setInt32(5, (lon * 1e7).round(), Endian.little);
  d.setUint16(9, radiusM, Endian.little);
  return b;
}

/// SET_DEMO: demo mode on or off (docs/ble-protocol.md, "Demo mode").
Uint8List encodeSetDemo(bool on) => Uint8List.fromList([Cmd.setDemo, on ? 1 : 0]);

/// The GPS module's switchable features (docs/gps-module.md). Power save can't
/// download SouthPAN's corrections, so switching one on switches the other off.
class GpsFeatures {
  const GpsFeatures({this.sea = false, this.southPan = false, this.powerSave = false});

  factory GpsFeatures.fromFlags(int f) =>
      GpsFeatures(sea: f & 1 != 0, southPan: f & 2 != 0, powerSave: f & 4 != 0);

  final bool sea;
  final bool southPan;
  final bool powerSave;

  int get flags => (sea ? 1 : 0) | (southPan ? 2 : 0) | (powerSave ? 4 : 0);

  GpsFeatures withSea(bool on) => GpsFeatures(sea: on, southPan: southPan, powerSave: powerSave);
  GpsFeatures withSouthPan(bool on) => GpsFeatures(sea: sea, southPan: on, powerSave: powerSave && !on);
  GpsFeatures withPowerSave(bool on) => GpsFeatures(sea: sea, southPan: southPan && !on, powerSave: on);

  @override
  bool operator ==(Object other) => other is GpsFeatures && other.flags == flags;
  @override
  int get hashCode => flags;
}

Uint8List encodeGetGps() => Uint8List.fromList([Cmd.getGps]);
Uint8List encodeSetGps(GpsFeatures f) => Uint8List.fromList([Cmd.setGps, f.flags]);

/// How bright the logger's screen is, in percent: for 30 s after a press, and
/// the rest of the time (0 for a black screen).
class ScreenLevels {
  const ScreenLevels({this.bright = 90, this.dim = 10});

  /// "90,5", as the phone keeps it.
  factory ScreenLevels.parse(String s) {
    final p = s.split(',');
    return ScreenLevels(bright: int.parse(p[0]), dim: int.parse(p[1]));
  }

  /// The logger takes a bright level from here to 100, so the screen can
  /// always be read, and a dim level from 0 to here.
  static const floor = 30;

  final int bright;
  final int dim;

  @override
  bool operator ==(Object other) => other is ScreenLevels && other.bright == bright && other.dim == dim;
  @override
  int get hashCode => Object.hash(bright, dim);
  @override
  String toString() => '$bright,$dim';
}

Uint8List encodeGetScreen() => Uint8List.fromList([Cmd.screen]);
Uint8List encodeSetScreen(ScreenLevels s) => Uint8List.fromList([Cmd.screen, s.bright, s.dim]);

/// START_FRESH: archive every log on the card (docs/ble-protocol.md, "Start fresh").
/// The word guards against a stray byte doing it.
///
/// With [from], only what was logged before then. Firmware from before
/// 2026-12-28 ignores it and archives everything.
Uint8List encodeStartFresh([DateTime? from]) {
  final b = Uint8List(from == null ? 6 : 10);
  b[0] = Cmd.startFresh;
  b.setAll(1, 'FRESH'.codeUnits);
  if (from != null) ByteData.sublistView(b).setUint32(6, from.millisecondsSinceEpoch ~/ 1000, Endian.little);
  return b;
}

/// ARCHIVES: list what Start fresh has put away on the card.
Uint8List encodeArchives() => Uint8List.fromList([Cmd.archives]);

/// OPEN_ARCHIVE: STATUS and SYNC read the archive [name] from here on, only
/// [streams] and only undated rows and days [fromDay] to [toDay] (YYYYMMDD, UTC).
Uint8List encodeOpenArchive(String name, int fromDay, int toDay, Set<LogStream> streams) {
  final b = Uint8List(10 + name.length);
  b[0] = Cmd.openArchive;
  ByteData.sublistView(b)
    ..setUint32(1, fromDay, Endian.little)
    ..setUint32(5, toDay, Endian.little);
  b[9] = streams.fold(0, (m, s) => m | (1 << s.code));
  b.setAll(10, name.codeUnits);
  return b;
}

/// OTA_BEGIN: an image of [size] bytes with build number [build].
/// [allowOlder] lets the logger take a build no newer than its own (a rollback).
Uint8List encodeOtaBegin(int size, int build, {bool allowOlder = false}) {
  final b = Uint8List(10);
  final d = ByteData.sublistView(b);
  b[0] = Cmd.otaBegin;
  d.setUint32(1, size, Endian.little);
  d.setUint32(5, build, Endian.little);
  b[9] = allowOlder ? 1 : 0;
  return b;
}

Uint8List encodeOtaData(int offset, Uint8List bytes) {
  final b = Uint8List(5 + bytes.length);
  b[0] = Cmd.otaData;
  ByteData.sublistView(b).setUint32(1, offset, Endian.little);
  b.setRange(5, b.length, bytes);
  return b;
}

Uint8List encodeOtaEnd(Uint8List signature) => Uint8List.fromList([Cmd.otaEnd, ...signature]);

// ---- Events ----

sealed class LoggerEvent {
  const LoggerEvent();
}

class HelloEvent extends LoggerEvent {
  const HelloEvent(this.version, this.chunk, {this.boot = 0, this.clockSet = false});
  final int version;
  final int chunk;
  final int boot;
  final bool clockSet;
}

class StreamEvent extends LoggerEvent {
  const StreamEvent({
    required this.stream,
    required this.firstDay,
    required this.lastDay,
    required this.segments,
    required this.total,
    required this.unsynced,
  });
  final LogStream stream;
  final int firstDay;
  final int lastDay;
  final int segments;
  final int total;

  /// Bytes this phone hasn't acknowledged.
  final int unsynced;
}

class StatusEndEvent extends LoggerEvent {
  const StatusEndEvent();
}

class SegmentEvent extends LoggerEvent {
  const SegmentEvent(this.stream, this.day, this.offset, this.length);
  final LogStream stream;
  final int day;
  final int offset;
  final int length;
}

class DataEvent extends LoggerEvent {
  const DataEvent(this.offset, this.bytes);
  final int offset;
  final Uint8List bytes;
}

class SegmentEndEvent extends LoggerEvent {
  const SegmentEndEvent(this.stream, this.day, this.end, this.crc);
  final LogStream stream;
  final int day;
  final int end;
  final int crc;
}

class SyncDoneEvent extends LoggerEvent {
  const SyncDoneEvent({this.unread = 0});

  /// Files or folders on the card with data for this phone that the logger
  /// couldn't read (0 from firmware that doesn't say).
  final int unread;
}

class AckedEvent extends LoggerEvent {
  const AckedEvent(this.stream, this.day, this.end);
  final LogStream stream;
  final int day;
  final int end;
}

class FetchedEvent extends LoggerEvent {
  const FetchedEvent(this.segments);
  final int segments;
}

class InfoEvent extends LoggerEvent {
  const InfoEvent({
    required this.cardMb,
    required this.freeMb,
    required this.boot,
    required this.buttons,
    required this.firmware,
  });
  final int cardMb;
  final int freeMb;
  final int boot;
  final int buttons;
  final String firmware;
}

/// One angler on the logger: who is on button [index].
class PersonEvent extends LoggerEvent {
  const PersonEvent({
    required this.index,
    required this.count,
    required this.buttons,
    required this.colour,
    required this.catches,
    required this.personId,
    required this.name,
  });
  final int index;
  final int count;
  final int buttons;
  final int colour;

  /// That button's catches this trip on the logger.
  final int catches;
  final int personId;
  final String name;
}

/// The logger's home geofence (HOME).
class HomeEvent extends LoggerEvent {
  const HomeEvent({required this.set, required this.lat, required this.lon, required this.radiusM, required this.away});
  final bool set;
  final double lat;
  final double lon;
  final int radiusM;

  /// A trip is under way (it's outside the fence).
  final bool away;
}

/// Whether the logger is in demo mode (DEMO).
class DemoEvent extends LoggerEvent {
  const DemoEvent(this.on);
  final bool on;
}

/// What the GPS chip said about one of its features (GPS).
enum GpsSettingState {
  unknown,
  checking,
  ok,
  refused,
  noAnswer;

  static GpsSettingState fromCode(int c) => c >= 0 && c < values.length ? values[c] : unknown;
}

/// The logger's screen levels (SCREEN).
class ScreenEvent extends LoggerEvent {
  const ScreenEvent(this.levels);
  final ScreenLevels levels;
}

/// The GPS module's features on the logger, and what the chip said (GPS).
class GpsEvent extends LoggerEvent {
  const GpsEvent({
    required this.features,
    required this.sea,
    required this.southPan,
    required this.powerSave,
    required this.quality,
    required this.sats,
    required this.chip,
  });
  final GpsFeatures features;
  final GpsSettingState sea;
  final GpsSettingState southPan;
  final GpsSettingState powerSave;

  /// The fix now: 0 none, 1 GPS, 2 with corrections.
  final int quality;
  final int sats;

  /// The chip's hardware version, "" until it answers.
  final String chip;

  /// The chip hasn't answered about everything yet.
  bool get checking => [sea, southPan, powerSave].contains(GpsSettingState.checking);

  /// "u-blox 7" for a hardware version this knows, else the version itself.
  String get chipName => switch (chip) {
        '' => '',
        '00040007' => 'u-blox 6',
        '00070000' => 'u-blox 7',
        '00080000' => 'u-blox 8',
        '00190000' => 'u-blox 9',
        '000A0000' => 'u-blox 10',
        _ => chip,
      };
}

/// The logger archived its logs (FRESH): where they went on the card.
class FreshEvent extends LoggerEvent {
  const FreshEvent(this.archive);
  final String archive;
}

/// A folder of logs that Start fresh put away on the logger's card (ARCHIVE).
class ArchiveEvent extends LoggerEvent {
  const ArchiveEvent({required this.name, required this.firstDay, required this.lastDay, required this.bytes});

  /// The folder's name: when it was made, "20261227-043112" (UTC), or
  /// "boot42" if the logger didn't know the time.
  final String name;

  /// The days with track in it (YYYYMMDD, UTC), or 0 if it has none.
  final int firstDay;
  final int lastDay;
  final int bytes;

  /// When it was put away, or null.
  DateTime? get madeAt {
    final m = RegExp(r'^(\d{4})(\d\d)(\d\d)-(\d\d)(\d\d)(\d\d)').firstMatch(name);
    if (m == null) return null;
    final v = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
    return DateTime.utc(v[0], v[1], v[2], v[3], v[4], v[5]);
  }
}

class ArchivesEndEvent extends LoggerEvent {
  const ArchivesEndEvent();
}

class ArchiveOpenEvent extends LoggerEvent {
  const ArchiveOpenEvent();
}

/// What the logger's last firmware update did (FW_INFO).
enum UpdateResult {
  none,
  updated,
  rolledBack,
  onTrial;

  static UpdateResult fromCode(int c) => c >= 0 && c < values.length ? values[c] : none;
}

class FwInfoEvent extends LoggerEvent {
  const FwInfoEvent({
    required this.build,
    required this.maxSize,
    required this.slot,
    required this.result,
    required this.keyReady,
    required this.version,
  });

  /// The running firmware's build number: 0 if it was built by hand.
  final int build;

  /// Bytes the update slot holds.
  final int maxSize;
  final int slot;
  final UpdateResult result;

  /// Whether the firmware has a signing key, so it can be updated over Bluetooth.
  final bool keyReady;

  /// The git commit it was built from.
  final String version;
}

class OtaReadyEvent extends LoggerEvent {
  const OtaReadyEvent(this.chunk, this.window);
  final int chunk;
  final int window;
}

class OtaAckEvent extends LoggerEvent {
  const OtaAckEvent(this.received);
  final int received;
}

class OtaDoneEvent extends LoggerEvent {
  const OtaDoneEvent();
}

class ErrorEvent extends LoggerEvent {
  const ErrorEvent(this.code, this.text);
  final int code;
  final String text;
  String get message => describeLoggerError(code, text);
}

class UnknownEvent extends LoggerEvent {
  const UnknownEvent(this.op);
  final int op;
}

class ProtocolException implements Exception {
  ProtocolException(this.message);
  final String message;
  @override
  String toString() => message;
}

String _text(Uint8List b, int from) => from >= b.length ? '' : latin1.decode(b.sublist(from));

LogStream _stream(int c) {
  final s = LogStream.fromCode(c);
  if (s == null) throw ProtocolException('Unknown stream $c');
  return s;
}

/// Decodes one TX notification. Throws [ProtocolException] if it's too short.
LoggerEvent decodeEvent(Uint8List b) {
  if (b.isEmpty) throw ProtocolException('Empty message');
  final d = ByteData.sublistView(b);
  void need(int n) {
    if (b.length < n) {
      throw ProtocolException('Message 0x${b[0].toRadixString(16)} too short (${b.length} bytes)');
    }
  }

  int u32(int at) => d.getUint32(at, Endian.little);
  int u16(int at) => d.getUint16(at, Endian.little);

  switch (b[0]) {
    case Evt.hello:
      need(4);
      return HelloEvent(b[1], u16(2), boot: b.length >= 8 ? u32(4) : 0, clockSet: b.length >= 9 && b[8] != 0);
    case Evt.stream:
      need(20);
      return StreamEvent(
        stream: _stream(b[1]),
        firstDay: u32(2),
        lastDay: u32(6),
        segments: u16(10),
        total: u32(12),
        unsynced: u32(16),
      );
    case Evt.statusEnd:
      return const StatusEndEvent();
    case Evt.segment:
      need(14);
      return SegmentEvent(_stream(b[1]), u32(2), u32(6), u32(10));
    case Evt.data:
      need(5);
      return DataEvent(u32(1), Uint8List.sublistView(b, 5));
    case Evt.segmentEnd:
      need(14);
      return SegmentEndEvent(_stream(b[1]), u32(2), u32(6), u32(10));
    case Evt.syncDone:
      return SyncDoneEvent(unread: b.length > 1 ? b[1] : 0);
    case Evt.acked:
      need(10);
      return AckedEvent(_stream(b[1]), u32(2), u32(6));
    case Evt.fetched:
      need(3);
      return FetchedEvent(u16(1));
    case Evt.info:
      need(14);
      return InfoEvent(cardMb: u32(1), freeMb: u32(5), boot: u32(9), buttons: b[13], firmware: _text(b, 14));
    case Evt.person:
      need(9);
      return PersonEvent(
        index: b[1],
        count: b[2],
        buttons: b[3],
        colour: b[4],
        catches: u16(5),
        personId: u16(7),
        name: _text(b, 9),
      );
    case Evt.fwInfo:
      need(12);
      return FwInfoEvent(
        build: u32(1),
        maxSize: u32(5),
        slot: b[9],
        result: UpdateResult.fromCode(b[10]),
        keyReady: b[11] != 0,
        version: _text(b, 12),
      );
    case Evt.otaReady:
      need(5);
      return OtaReadyEvent(u16(1), u16(3));
    case Evt.otaAck:
      need(5);
      return OtaAckEvent(u32(1));
    case Evt.otaDone:
      return const OtaDoneEvent();
    case Evt.home:
      need(13);
      return HomeEvent(
        set: b[1] != 0,
        lat: d.getInt32(2, Endian.little) / 1e7,
        lon: d.getInt32(6, Endian.little) / 1e7,
        radiusM: u16(10),
        away: b[12] != 0,
      );
    case Evt.demo:
      need(2);
      return DemoEvent(b[1] != 0);
    case Evt.screen:
      need(3);
      return ScreenEvent(ScreenLevels(bright: b[1], dim: b[2]));
    case Evt.gps:
      need(7);
      return GpsEvent(
        features: GpsFeatures.fromFlags(b[1]),
        sea: GpsSettingState.fromCode(b[2]),
        southPan: GpsSettingState.fromCode(b[3]),
        powerSave: GpsSettingState.fromCode(b[4]),
        quality: b[5],
        sats: b[6],
        chip: _text(b, 7),
      );
    case Evt.fresh:
      return FreshEvent(_text(b, 1));
    case Evt.archive:
      need(14);
      return ArchiveEvent(firstDay: u32(1), lastDay: u32(5), bytes: u32(9), name: _text(b, 13));
    case Evt.archivesEnd:
      return const ArchivesEndEvent();
    case Evt.archiveOpen:
      return const ArchiveOpenEvent();
    case Evt.error:
      need(2);
      return ErrorEvent(b[1], _text(b, 2));
    default:
      return UnknownEvent(b[0]);
  }
}

/// A day as the protocol writes it: YYYYMMDD as a number, 0 for undated.
int dayNumber(DateTime utc) => utc.year * 10000 + utc.month * 100 + utc.day;

/// The UTC date of a day number, or null for 0 (undated).
DateTime? dayDate(int day) =>
    day == 0 ? null : DateTime.utc(day ~/ 10000, (day ~/ 100) % 100, day % 100);
