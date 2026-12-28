import 'dart:math' as math;

/// Battery profiles, worked out from the logger's power readings: each set of
/// batteries the logger has run on, how long it was switched on with them, and
/// how the charge fell. The rules match the logger's own gauge
/// (src/battery_gauge.cpp), so the two agree on what a new set is.
///
/// The logger can't tell a recharged set from a different one: either starts a
/// new profile.

/// One power reading on the way in. [time] is null when the boot never had GPS time.
/// [transfer]: a phone was connected (or, in older firmware, the logger was in Transfer mode).
typedef BatteryReading = ({
  int boot,
  int uptimeMs,
  DateTime? time,
  int millivolts,
  String source,
  int? backlightPct,
  bool transfer,
});

/// A firmware update over Bluetooth finishing: the logger restarts straight after.
typedef FirmwareUpdate = ({int boot, int uptimeMs});

/// A point on a set's curve: hours switched on so far, and what was left then.
typedef ChargePoint = ({double hours, double percent, int millivolts});

/// Millivolts and percentage left, as in kCurve in src/battery_gauge.cpp.
const _curve = [
  (4180, 100), (4126, 97), (4072, 90), (4010, 80), (3964, 71), (3907, 61), (3868, 51), (3825, 41), //
  (3783, 35), (3737, 28), (3680, 22), (3612, 15), (3543, 9), (3493, 5), (3397, 2), (3300, 0),
];

double percentFromMillivolts(int mv) {
  if (mv >= _curve.first.$1) return 100;
  for (var i = 1; i < _curve.length; i++) {
    final (lowMv, lowPct) = _curve[i];
    if (mv >= lowMv) {
      final (highMv, highPct) = _curve[i - 1];
      return lowPct + (mv - lowMv) / (highMv - lowMv) * (highPct - lowPct);
    }
  }
  return 0;
}

/// A new or recharged set, rather than the same one recovering at rest
/// (freshPack in src/battery_gauge.cpp).
bool _isFresh(double percent, double? last, bool charged) {
  if (last == null || percent > last + 20) return true;
  return percent > last + 5 && (charged || percent >= 95);
}

class BatterySet {
  BatterySet._();

  /// The first and last readings with a known time. [first] is a little late
  /// when [firstIsLate]: the logger had no GPS time when the set went in, or
  /// the readings on this phone only begin part way through its charge.
  DateTime? first;
  DateTime? last;
  bool firstIsLate = false;

  /// Time switched on with this set, off time and USB left out.
  Duration on = Duration.zero;

  /// Hours on at each firmware update done with this set.
  final List<double> updates = [];

  final List<ChargePoint> _measured = [];
  List<ChargePoint>? _curve;

  /// The charge as it fell. Empty if the screen never dimmed long enough to measure it.
  List<ChargePoint> get curve => _curve ??= _falling(_measured);

  double get _hours => on.inMilliseconds / Duration.millisecondsPerHour;
  double? get startPercent => curve.isEmpty ? null : curve.first.percent;
  double? get percent => curve.isEmpty ? null : curve.last.percent;
  int? get millivolts => curve.isEmpty ? null : curve.last.millivolts;

  /// What the firmware updates took: from the last measurement before each to
  /// the first after it, so the time connected around it is in there too.
  late final ({double hours, double percent}) updateCost = () {
    var hours = 0.0, percent = 0.0;
    int? counted; // two updates with no measurement between them are one gap
  for (final u in updates) {
      final after = curve.indexWhere((p) => p.hours > u);
      if (after < 1 || after == counted) continue;
      counted = after;
      hours += curve[after].hours - curve[after - 1].hours;
      percent += curve[after - 1].percent - curve[after].percent;
    }
    return (hours: hours, percent: percent);
  }();

  /// Percentage points used per hour on, firmware updates left out, once there
  /// are 2 hours and 5 points to go on.
  double? get percentPerHour {
    if (curve.isEmpty) return null;
    final used = curve.first.percent - curve.last.percent - updateCost.percent;
    final hours = curve.last.hours - curve.first.hours - updateCost.hours;
    return hours < 2 || used < 5 ? null : used / hours;
  }

  /// Switched-on hours left at the rate so far.
  double? get hoursLeft => percentPerHour == null ? null : percent! / percentPerHour!;

  void _add(_Run run) {
    final before = _hours;
    for (final r in run.readings) {
      if (r.time == null) {
        if (first == null) firstIsLate = true;
        continue;
      }
      first ??= r.time;
      last = r.time;
    }
    for (final s in run.steady) {
      _measured.add((
        hours: before + s.sinceStart.inMilliseconds / Duration.millisecondsPerHour,
        percent: s.percent,
        millivolts: s.millivolts,
      ));
    }
    _curve = null;
    for (final u in run.updates) {
      updates.add(before + (u - run.readings.first.uptimeMs) / Duration.millisecondsPerHour);
    }
    on += run.length;
  }
}

/// The falling line closest to [measured]. On one set the charge only goes
/// down, but the voltage also dips under a load and recovers at rest. Where it
/// rises again, the points either side are averaged (pool adjacent violators),
/// so a dip that recovers doesn't count as charge used.
List<ChargePoint> _falling(List<ChargePoint> measured) {
  final blocks = <({double sum, int n})>[];
  for (final p in measured) {
    var b = (sum: p.percent, n: 1);
    while (blocks.isNotEmpty && blocks.last.sum / blocks.last.n < b.sum / b.n) {
      final a = blocks.removeLast();
      b = (sum: a.sum + b.sum, n: a.n + b.n);
    }
    blocks.add(b);
  }
  final out = <ChargePoint>[];
  for (final b in blocks) {
    for (var i = 0; i < b.n; i++) {
      final p = measured[out.length];
      out.add((hours: p.hours, percent: b.sum / b.n, millivolts: p.millivolts));
    }
  }
  return out;
}

/// Readings on battery with nothing between them: one start of the logger, or
/// the part of it before or after USB.
class _Run {
  _Run(this.charged);

  /// USB or a charger was connected since the last run.
  final bool charged;
  final readings = <BatteryReading>[];

  /// Uptimes of the firmware updates in this run.
  final updates = <int>[];

  Duration get length => Duration(milliseconds: readings.last.uptimeMs - readings.first.uptimeMs);

  /// The readings with the screen dim and Bluetooth off since the one before,
  /// the load the curve was measured at. (Bluetooth pulls the voltage down as a
  /// bright screen does, and that looked like a big drop at every firmware
  /// update.) Each takes the highest of the last five, so a dip while
  /// the card is written doesn't count.
  late final steady = () {
    final out = <({Duration sinceStart, double percent, int millivolts})>[];
    final recent = <int>[];
    for (var i = 1; i < readings.length; i++) {
      if (!_light(readings[i]) || !_light(readings[i - 1])) {
        recent.clear();
        continue;
      }
      recent.add(readings[i].millivolts);
      if (recent.length > 5) recent.removeAt(0);
      final mv = recent.reduce(math.max);
      out.add((
        sinceStart: Duration(milliseconds: readings[i].uptimeMs - readings.first.uptimeMs),
        percent: percentFromMillivolts(mv),
        millivolts: mv,
      ));
    }
    return out;
  }();

  /// What the run started at. With no steady reading, the highest of the rest:
  /// a bright screen only pulls the voltage down, so it's at least that.
  double get startPercent => steady.isNotEmpty
      ? steady.first.percent
      : percentFromMillivolts(readings.map((r) => r.millivolts).reduce(math.max));

  static bool _light(BatteryReading r) => !r.transfer && r.backlightPct != null && r.backlightPct! <= 30; // the most a dim screen can be set to
}

/// The sets in [readings] (in boot and uptime order), oldest first. Ones the
/// logger ran on for under [shortest] are left out (cells tried for a moment),
/// except the latest.
List<BatterySet> batterySets(
  Iterable<BatteryReading> readings, {
  Iterable<FirmwareUpdate> updates = const [],
  Duration shortest = const Duration(minutes: 15),
}) {
  final runs = <_Run>[];
  var charged = false;
  var open = false;
  int? boot;
  for (final r in readings) {
    if (r.source == 'external') {
      charged = true;
      open = false;
    }
    if (r.source != 'battery') continue;
    if (!open || r.boot != boot) {
      runs.add(_Run(charged));
      charged = false;
      open = true;
      boot = r.boot;
    }
    runs.last.readings.add(r);
  }

  final lastRun = {for (final r in runs) r.readings.first.boot: r};
  for (final u in updates) {
    // The logger restarts after an update, so it's the boot's last run, if that was on battery.
    final run = lastRun[u.boot];
    if (run != null && u.uptimeMs >= run.readings.first.uptimeMs) run.updates.add(u.uptimeMs);
  }

  final sets = <BatterySet>[];
  double? level; // the current set's last known charge
  for (final run in runs) {
    if (sets.isEmpty || _isFresh(run.startPercent, level, run.charged)) {
      sets.add(BatterySet._()..firstIsLate = sets.isEmpty && run.startPercent < 95);
      level = null;
    }
    sets.last._add(run);
    level = sets.last.percent ?? math.min(level ?? 100, run.startPercent);
  }
  return [
    for (final s in sets)
      if (s == sets.last || s.on >= shortest) s,
  ];
}
