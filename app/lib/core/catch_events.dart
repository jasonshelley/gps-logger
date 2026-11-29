/// Works out the catches from the events stream: every `catch` row, dated
/// from its boot's `clock` event if it had no time, less the ones an `undo`
/// row cancels (docs/data-format.md, "events").
library;

import 'streams.dart';

class DerivedCatch {
  const DerivedCatch({
    required this.key,
    this.time,
    this.button,
    this.personId,
    required this.name,
    this.lat,
    this.lon,
    this.fixAgeS,
  });

  /// "boot:uptime_ms" for a catch logged by the stream firmware, or the row
  /// itself for a migrated one. Stable across syncs.
  final String key;

  /// UTC; null if the catch's boot never had GPS time.
  final DateTime? time;
  final int? button;
  final int? personId;

  /// The angler's name when the catch was logged.
  final String name;
  final double? lat;
  final double? lon;
  final int? fixAgeS;
}

String catchKey(LogEvent e) =>
    e.boot != null && e.uptimeMs != null ? '${e.boot}:${e.uptimeMs}' : e.key;

/// The clock event of each boot.
Map<int, BootClock> bootClocks(Iterable<LogEvent> events) {
  final out = <int, BootClock>{};
  for (final e in events) {
    if (e.type != 'clock' || e.boot == null || e.uptimeMs == null || e.time == null) continue;
    out.putIfAbsent(e.boot!, () => (time: e.time!, uptimeMs: e.uptimeMs!));
  }
  return out;
}

/// The catches that stand, in the order logged. [events] must be in the
/// order they were written (the order they arrive in the stream).
List<DerivedCatch> deriveCatches(List<LogEvent> events) {
  final clocks = bootClocks(events);
  final live = <String, DerivedCatch>{};
  final order = <String>[];

  bool sameAngler(DerivedCatch c, LogEvent undo) => undo.personId != null && c.personId != null
      ? c.personId == undo.personId
      : c.name.toLowerCase() == (undo.name ?? '').toLowerCase();

  for (final e in events) {
    if (e.type == 'catch') {
      final key = catchKey(e);
      if (live.containsKey(key)) continue; // the same row twice (a repeated migration)
      var time = e.time;
      if (time == null && e.boot != null && e.uptimeMs != null) time = dateFromClock(clocks[e.boot], e.uptimeMs!);
      live[key] = DerivedCatch(
        key: key,
        time: time,
        button: e.button,
        personId: e.personId,
        name: e.name ?? 'Catch',
        lat: e.lat,
        lon: e.lon,
        fixAgeS: e.fixAgeS,
      );
      order.add(key);
    } else if (e.type == 'undo') {
      final target = e.detail.startsWith('catch') ? e.detail.substring(5).trim() : '';
      String? hit;
      if (RegExp(r'^\d+:\d+$').hasMatch(target)) {
        hit = live.containsKey(target) ? target : null;
      } else {
        // Migrated: "catch <time_utc>", or nothing for that person's latest catch.
        final at = parseUtc(target);
        for (final k in order.reversed) {
          final c = live[k];
          if (c == null || !sameAngler(c, e)) continue;
          if (at == null || c.time == at) {
            hit = k;
            break;
          }
        }
      }
      if (hit != null) live.remove(hit);
    }
  }
  return [for (final k in order) ?live[k]];
}
