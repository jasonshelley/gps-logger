import 'dart:math' as math;

import 'package:catch_log/core/log_csv.dart';

/// A made-up five-hour session at one fix a second, with GPS wobble: motor
/// out, six drifts with motoring between, motor home. Jase leads 5–4 going
/// into the last drift and Matt takes it 6–5 (the replay mock's story).
(List<TrackPoint>, List<CatchEvent>) sampleSession() {
  final rnd = math.Random(7);
  final start = DateTime.utc(2026, 12, 12, 19, 5); // 6:05 am AEDT
  // Sydenham Inlet, metres east/north of a point near the boat ramp.
  const lat0 = -37.7935, lon0 = 148.9105;
  final mPerLon = 111320 * math.cos(lat0 * math.pi / 180);
  final pts = <TrackPoint>[];
  var t = start;
  var x = 0.0, y = 0.0;
  void fix() {
    pts.add(TrackPoint(
      time: t,
      lat: lat0 + (y + (rnd.nextDouble() - .5) * 6) / 111320,
      lon: lon0 + (x + (rnd.nextDouble() - .5) * 6) / mPerLon,
    ));
    t = t.add(const Duration(seconds: 1));
  }

  void motorTo(double tx, double ty) {
    const v = 8.0; // m/s, about 29 km/h
    final d = math.sqrt((tx - x) * (tx - x) + (ty - y) * (ty - y));
    final n = (d / v).ceil();
    final sx = x, sy = y;
    for (var i = 1; i <= n; i++) {
      x = sx + (tx - sx) * i / n;
      y = sy + (ty - sy) * i / n;
      fix();
    }
  }

  void drift(double dx, double dy, int minutes) {
    final n = minutes * 60;
    final sx = x, sy = y;
    for (var i = 1; i <= n; i++) {
      x = sx + dx * i / n;
      y = sy + dy * i / n;
      fix();
    }
  }

  final catches = <CatchEvent>[];
  void c(String who, int minutesIn) => catches.add(CatchEvent(angler: who, time: start.add(Duration(minutes: minutesIn))));

  const drifts = [
    // east, north (m), drift (m), minutes
    (900.0, 1800.0, 350.0, -300.0, 45),
    (3600.0, 3900.0, 500.0, 120.0, 50),
    (4100.0, 2000.0, -200.0, -400.0, 40),
    (500.0, 3200.0, 450.0, -150.0, 55),
    (2300.0, 4300.0, 300.0, -120.0, 35),
    (1200.0, 1500.0, 250.0, -280.0, 40),
  ];
  fix();
  final at = <int>[];
  for (final (ex, ny, dx, dy, mins) in drifts) {
    motorTo(ex, ny);
    at.add(t.difference(start).inMinutes);
    drift(dx, dy, mins);
  }
  motorTo(0, 0);
  // Drift starts (minutes in) set where each fish lands.
  c('Matt', at[0] + 22);
  c('Jase', at[1] + 10);
  c('Jase', at[1] + 28);
  c('Matt', at[2] + 12);
  c('Matt', at[2] + 24);
  c('Jase', at[3] + 22);
  c('Matt', at[3] + 38);
  c('Jase', at[3] + 50);
  c('Jase', at[4] + 18);
  c('Matt', at[5] + 20);
  c('Matt', at[5] + 35);
  return (pts, catches);
}
