import 'dart:math' as math;

import 'package:catch_log/core/log_csv.dart';

/// A made-up five-hour session at one fix a second, with GPS wobble: motor
/// out, six drifts with motoring between, motor home. Jase leads 5–4 going
/// into the last drift and Matt takes it 6–5 (the replay mock's story).
(List<TrackPoint>, List<CatchEvent>) sampleSession() {
  final rnd = math.Random(7);
  final start = DateTime.utc(2026, 12, 12, 19, 5); // 6:05 am AEDT
  // Sydenham Inlet, metres east/north of the middle of the main basin. Every
  // leg was checked to stay 70 m inside the OpenStreetMap shoreline.
  const lat0 = -37.765, lon0 = 148.98;
  final mPerLon = 111320 * math.cos(lat0 * math.pi / 180);
  final pts = <TrackPoint>[];
  var t = start;
  var x = -2400.0, y = -950.0; // the western end, where the river comes in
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

  // A north-easterly all day: every drift runs the same way, south-west
  // with the wind, and only its length changes.
  const drifts = [
    // east, north (m), drift (m), minutes, motor via (m) on the way there
    (-1500.0, -350.0, -264.0, -198.0, 45, <(double, double)>[]),
    (800.0, 1650.0, -296.0, -222.0, 50, [(-300.0, 300.0)]),
    (1700.0, 500.0, -240.0, -180.0, 40, [(700.0, 450.0)]),
    (-1500.0, 150.0, -320.0, -240.0, 55, <(double, double)>[]),
    (500.0, 1000.0, -208.0, -156.0, 35, [(-400.0, 300.0)]),
    (-500.0, -550.0, -240.0, -180.0, 40, <(double, double)>[]),
  ];
  fix();
  final at = <int>[];
  for (final (ex, ny, dx, dy, mins, via) in drifts) {
    for (final (vx, vy) in via) {
      motorTo(vx, vy);
    }
    motorTo(ex, ny);
    at.add(t.difference(start).inMinutes);
    drift(dx, dy, mins);
  }
  motorTo(-1400, -500);
  motorTo(-2400, -950);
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
