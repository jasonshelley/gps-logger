/// Reads the logger's data streams (`docs/data-format.md`): track points,
/// events and power readings, one CSV row each, every row ending in a
/// CRC-16 check column.
library;

import 'log_csv.dart';

/// CRC-16/CCITT-FALSE: polynomial 0x1021, initial 0xFFFF, no reflection, no
/// final XOR. The logger's `check` column. The CRC of "123456789" is 0x29B1.
int crc16(String s) {
  var crc = 0xFFFF;
  for (final c in s.codeUnits) {
    crc ^= (c & 0xFF) << 8;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 0x8000) != 0 ? ((crc << 1) ^ 0x1021) & 0xFFFF : (crc << 1) & 0xFFFF;
    }
  }
  return crc;
}

/// The row without its check column if the check matches, otherwise null
/// (a header, or a row damaged by a power cut).
String? verifiedRow(String line) {
  if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
  final comma = line.lastIndexOf(',');
  if (comma < 0 || line.length - comma != 5) return null;
  final check = int.tryParse(line.substring(comma + 1), radix: 16);
  if (check == null) return null;
  final body = line.substring(0, comma);
  return crc16(body) == check ? body : null;
}

/// The columns each stream's header names, used when a piece of a file
/// arrives without its header row.
const trackColumns = [
  'time_utc', 'lat', 'lon', 'alt_m', 'speed_kmh', 'course_deg', 'hdop', //
  'sats_tracked', 'sats_visible', 'fix_quality', 'fix_mode', 'check',
];
const eventColumns = [
  'time_utc', 'boot', 'uptime_ms', 'type', 'button', 'person_id', 'name', //
  'lat', 'lon', 'fix_age_s', 'detail', 'check',
];
const powerColumns = ['time_utc', 'boot', 'uptime_ms', 'battery_mv', 'source', 'mode', 'backlight_pct', 'check'];

/// Columns by name, from a header row or the defaults.
class Columns {
  Columns(List<String> names) : _index = {for (final (i, n) in names.indexed) n.trim(): i};
  final Map<String, int> _index;

  String get(List<String> f, String name) {
    final i = _index[name];
    return i == null || i >= f.length ? '' : f[i].trim();
  }

  /// A header row starts with time_utc and has no check of its own.
  static bool isHeader(String line) => line.startsWith('time_utc,');
}

final _decimal = RegExp(r'^-?\d+(\.\d+)?$');
double? _num(String s) => _decimal.hasMatch(s) ? double.parse(s) : null;
int? _int(String s) => RegExp(r'^\d+$').hasMatch(s) ? int.parse(s) : null;

DateTime? parseUtc(String s) {
  if (s.isEmpty) return null;
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$').hasMatch(s)) return null;
  return DateTime.tryParse(s)?.toUtc();
}

bool _validLatLon(double? lat, double? lon) =>
    lat != null && lon != null && lat.abs() <= 90 && lon.abs() <= 180 && !(lat == 0 && lon == 0);

/// One row of the events stream.
class LogEvent {
  const LogEvent({
    required this.key,
    this.time,
    this.boot,
    this.uptimeMs,
    required this.type,
    this.button,
    this.personId,
    this.name,
    this.lat,
    this.lon,
    this.fixAgeS,
    this.detail = '',
  });

  /// The row as written, less its check: unique, so re-imports are harmless.
  final String key;
  final DateTime? time;
  final int? boot;
  final int? uptimeMs;
  final String type;

  /// Catch and undo rows: the button, from 1.
  final int? button;
  final int? personId;
  final String? name;
  final double? lat;
  final double? lon;
  final int? fixAgeS;
  final String detail;
}

/// One row of the power stream.
class PowerReading {
  const PowerReading({
    this.time,
    required this.boot,
    required this.uptimeMs,
    required this.millivolts,
    required this.source,
    required this.mode,
    this.backlightPct,
  });
  final DateTime? time;
  final int boot;
  final int uptimeMs;
  final int millivolts;
  final String source;
  final String mode;
  final int? backlightPct;
}

/// Rows read from some lines of a stream.
class StreamRows<T> {
  StreamRows(this.rows, this.bad);
  final List<T> rows;

  /// Lines that failed their check or couldn't be read.
  final int bad;
}

/// Reads rows from [lines] of one stream. A header line, when present, sets
/// the columns; otherwise [defaults] do. [parse] returns null for a row it
/// can't use.
StreamRows<T> _readRows<T>(Iterable<String> lines, List<String> defaults, T? Function(List<String>, Columns) parse) {
  var cols = Columns(defaults);
  final out = <T>[];
  var bad = 0;
  for (final raw in lines) {
    final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
    if (line.isEmpty) continue;
    if (Columns.isHeader(line)) {
      cols = Columns(line.split(','));
      continue;
    }
    final body = verifiedRow(line);
    if (body == null) {
      bad++;
      continue;
    }
    final row = parse(body.split(','), cols);
    if (row == null) {
      bad++;
    } else {
      out.add(row);
    }
  }
  return StreamRows(out, bad);
}

StreamRows<TrackPoint> readTrackRows(Iterable<String> lines) => _readRows(lines, trackColumns, (f, c) {
      final time = parseUtc(c.get(f, 'time_utc'));
      final lat = _num(c.get(f, 'lat')), lon = _num(c.get(f, 'lon'));
      if (time == null || !_validLatLon(lat, lon)) return null;
      return TrackPoint(
        time: time,
        lat: lat!,
        lon: lon!,
        altM: _num(c.get(f, 'alt_m')),
        speedKmh: _num(c.get(f, 'speed_kmh')),
        courseDeg: _num(c.get(f, 'course_deg')),
        hdop: _num(c.get(f, 'hdop')),
        sats: _int(c.get(f, 'sats_tracked')),
      );
    });

StreamRows<LogEvent> readEventRows(Iterable<String> lines) => _readRows(lines, eventColumns, (f, c) {
      // Firmware a0e22d2 wrote rows without a button (boot, clock, anglers...)
      // one field short: button and person_id, but no name. Put the name back.
      if (f.length == eventColumns.length - 2) f = [...f.take(6), '', ...f.skip(6)];
      final type = c.get(f, 'type');
      if (type.isEmpty) return null;
      final lat = _num(c.get(f, 'lat')), lon = _num(c.get(f, 'lon'));
      final hasPos = _validLatLon(lat, lon);
      final name = c.get(f, 'name');
      return LogEvent(
        key: f.join(','),
        time: parseUtc(c.get(f, 'time_utc')),
        boot: _int(c.get(f, 'boot')),
        uptimeMs: _int(c.get(f, 'uptime_ms')),
        type: type,
        button: _int(c.get(f, 'button')),
        personId: _int(c.get(f, 'person_id')),
        name: name.isEmpty ? null : name,
        lat: hasPos ? lat : null,
        lon: hasPos ? lon : null,
        fixAgeS: _int(c.get(f, 'fix_age_s')),
        detail: c.get(f, 'detail'),
      );
    });

StreamRows<PowerReading> readPowerRows(Iterable<String> lines) => _readRows(lines, powerColumns, (f, c) {
      final boot = _int(c.get(f, 'boot')), up = _int(c.get(f, 'uptime_ms'));
      final mv = _int(c.get(f, 'battery_mv'));
      if (boot == null || up == null || mv == null) return null;
      return PowerReading(
        time: parseUtc(c.get(f, 'time_utc')),
        boot: boot,
        uptimeMs: up,
        millivolts: mv,
        source: c.get(f, 'source'),
        mode: c.get(f, 'mode'),
        backlightPct: _int(c.get(f, 'backlight_pct')),
      );
    });

/// When the GPS first set the clock in each boot: (UTC, uptime then).
typedef BootClock = ({DateTime time, int uptimeMs});

/// The time of a row logged before the clock was set, from its boot's
/// `clock` event: clock time − (clock uptime − row uptime). Null when that
/// boot never had GPS time.
DateTime? dateFromClock(BootClock? clock, int uptimeMs) =>
    clock?.time.subtract(Duration(milliseconds: clock.uptimeMs - uptimeMs));

/// An angler as an `anglers` event records them.
class AnglerEntry {
  const AnglerEntry(this.button, this.personId, this.name, this.colour);
  final int button;
  final int personId;
  final String name;
  final String colour;
}

/// "1:3:Jase:blue|2:7:Matt:orange" -> the entries. Bad parts are skipped.
List<AnglerEntry> parseAnglersDetail(String detail) {
  final out = <AnglerEntry>[];
  for (final part in detail.split('|')) {
    final f = part.split(':');
    if (f.length != 4) continue;
    final b = int.tryParse(f[0]), id = int.tryParse(f[1]);
    if (b == null || id == null || f[2].isEmpty) continue;
    out.add(AnglerEntry(b, id, f[2], f[3]));
  }
  return out;
}
