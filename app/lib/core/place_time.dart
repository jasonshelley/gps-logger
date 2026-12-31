import 'dart:convert';
import 'dart:typed_data';

import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Dates and times where something happened. Everything is stored in UTC and
/// shown in the time zone of its position, daylight saving included, whatever
/// zone the phone is in now.
///
/// The zone comes from a map of the world's zones the app carries
/// (assets/timezones/zones.bin, made by tools/make_timezones.py), so it needs
/// no signal. The logger has the same map (src/tz_map.h).

const String zoneMapAsset = 'assets/timezones/zones.bin';

ZoneMap? _map;

/// Reads the map. Call once at the start, before anything is shown.
void loadZoneMap(ByteData data) {
  tzdata.initializeTimeZones();
  _map = ZoneMap(data);
}

/// The instant [ms] on the clock at [lat], [lon]. With no position (or before
/// [loadZoneMap]) it's the phone's own clock.
DateTime placeTime(int ms, double? lat, double? lon) {
  final z = _zone(lat, lon);
  return z == null ? DateTime.fromMillisecondsSinceEpoch(ms) : tz.TZDateTime.fromMillisecondsSinceEpoch(z, ms);
}

/// The other way: what a clock at [lat], [lon] called this date and time.
DateTime fromPlaceClock(double? lat, double? lon, int year, int month, int day, [int hour = 0, int minute = 0, int second = 0]) {
  final z = _zone(lat, lon);
  return z == null
      ? DateTime(year, month, day, hour, minute, second)
      : tz.TZDateTime(z, year, month, day, hour, minute, second);
}

/// [t] as a clock shows it: a [placeTime] as it is, anything else on the phone's clock.
DateTime wallClock(DateTime t) => t is tz.TZDateTime ? t : t.toLocal();

/// The calendar day of [t], as yyyymmdd.
int dayOf(DateTime t) {
  final w = wallClock(t);
  return w.year * 10000 + w.month * 100 + w.day;
}

tz.Location? _zone(double? lat, double? lon) {
  final m = _map;
  return m == null || lat == null || lon == null ? null : m.locationAt(lat, lon);
}

/// The map file: a quadtree of the world's zones. tools/make_timezones.py
/// describes the format.
class ZoneMap {
  ZoneMap(this._d) {
    final b = _d.buffer.asUint8List(_d.offsetInBytes, _d.lengthInBytes);
    if (ascii.decode(b.sublist(0, 4)) != 'TZM1') throw const FormatException('Not a time zone map');
    _nodes = _d.getUint32(12, Endian.little);
    // Name, NUL, POSIX rule, NUL for each zone. The rules are for the logger.
    final text = ascii.decode(b.sublist(16, _nodes)).split('\u0000');
    names = [for (var i = 0; i < b[4]; i++) text[i * 2]];
  }

  static const _zoneBit = 0x800000;
  final ByteData _d;
  late final int _nodes;

  /// One name for each group of zones that keep the same time.
  late final List<String> names;

  String nameAt(double lat, double lon) {
    var v = _d.getUint32(8, Endian.little) - 1; // the last node is the whole square
    var top = 180.0, left = -180.0, size = 360.0;
    while (v & _zoneBit == 0) {
      size /= 2;
      var q = 0;
      if (lat <= top - size) {
        q += 2;
        top -= size;
      }
      if (lon >= left + size) {
        q += 1;
        left += size;
      }
      final p = _nodes + v * 12 + q * 3;
      v = _d.getUint16(p, Endian.little) | _d.getUint8(p + 2) << 16;
    }
    return names[v & ~_zoneBit];
  }

  tz.Location locationAt(double lat, double lon) => tz.getLocation(nameAt(lat, lon));
}
