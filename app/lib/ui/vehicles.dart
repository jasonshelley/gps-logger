import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/geo.dart';
import '../core/trips.dart';
import '../core/log_csv.dart';
import '../core/ways.dart';

/// The boat, the car and the two of them on foot, from above and heading
/// right, for whichever they were in at that moment. The same drawings as the
/// TV review (assets/review/index.html, BYS) and the replay page.
void paintVehicle(Canvas canvas, By by, List<Color> anglers) {
  const ink = Color(0xFF14191D);
  final a = anglers.isNotEmpty ? anglers[0] : Colors.white, b = anglers.length > 1 ? anglers[1] : a;
  void shape(ui.Path p, Color c, [double edge = 0]) {
    canvas.drawPath(p, Paint()..color = c);
    if (edge > 0) {
      canvas.drawPath(
          p,
          Paint()
            ..color = ink
            ..style = PaintingStyle.stroke
            ..strokeWidth = edge
            ..strokeJoin = StrokeJoin.round);
    }
  }

  void dot(double x, double y, double r, Color c) => canvas.drawCircle(Offset(x, y), r, Paint()..color = c);
  ui.Path oval(double x, double y, double rx, double ry) =>
      ui.Path()..addOval(Rect.fromCenter(center: Offset(x, y), width: rx * 2, height: ry * 2));
  switch (by) {
    case By.boat:
      shape(
          ui.Path()
            ..moveTo(26, 0)
            ..quadraticBezierTo(10, -12, -20, -9.5)
            ..lineTo(-20, 9.5)
            ..quadraticBezierTo(10, 12, 26, 0)
            ..close(),
          Colors.white,
          3);
      dot(-8, 0, 5, a);
      dot(7, 0, 5, b);
    case By.car:
      for (final x in const [-19.0, 8.0]) {
        for (final y in const [-14.0, 9.5]) {
          canvas.drawRRect(
              RRect.fromRectAndRadius(Rect.fromLTWH(x, y, 10, 4.5), const Radius.circular(1.5)), Paint()..color = ink);
        }
      }
      shape(
          ui.Path()
            ..addRRect(RRect.fromRectAndCorners(const Rect.fromLTRB(-25, -11.5, 25, 11.5),
                topLeft: const Radius.circular(5),
                bottomLeft: const Radius.circular(5),
                topRight: const Radius.circular(9),
                bottomRight: const Radius.circular(9))),
          const Color(0xFFFFC928),
          3);
      const glass = Color(0xFF27434F);
      shape(
          ui.Path()
            ..moveTo(12, -8.5)
            ..quadraticBezierTo(16, 0, 12, 8.5)
            ..lineTo(5, 7)
            ..quadraticBezierTo(8, 0, 5, -7)
            ..close(),
          glass);
      shape(
          ui.Path()
            ..moveTo(-20, -7.5)
            ..lineTo(-15, -6.5)
            ..lineTo(-15, 6.5)
            ..lineTo(-20, 7.5)
            ..close(),
          glass);
      dot(-3.5, -4.7, 4, a);
      dot(-3.5, 4.7, 4, b);
    case By.foot:
      for (final (y, c, s) in [(-13.0, a, 1.0), (13.0, b, -1.0)]) {
        shape(oval(8, y - 5 * s, 6, 3.5), ink); // the feet
        shape(oval(-8, y + 5 * s, 6, 3.5), ink);
        shape(oval(0, y, 8, 11.5), c, 2.2);
        shape(oval(1, y, 4.8, 4.8), const Color(0xFFF8F1D4), 1.6); // the hat
        dot(1, y, 2, const Color(0xFFD9C48A));
      }
  }
}

/// Which way they were heading at [t], in radians clockwise from east: over a
/// few minutes on a drift and seconds under way, so GPS wobble doesn't spin
/// them, and nothing from before [from] or after [to]. [last] where they hardly
/// moved.
double headingAt(List<TrackPoint> track, int t, {required bool drifting, double last = 0, int? from, int? to}) {
  final w = drifting ? 180000 : 20000;
  final a = positionAt(track, from == null ? t - w : math.max(from, t - w)),
      b = positionAt(track, to == null ? t + w : math.min(to, t + w));
  if (a == null || b == null || haversineM(a.$1, a.$2, b.$1, b.$2) < 6) return last;
  return math.atan2(a.$1 - b.$1, (b.$2 - a.$2) * math.cos(a.$1 * math.pi / 180));
}

/// A drawing as a PNG, [size] pixels across, for the map's own layers.
Future<Uint8List> vehiclePng(By by, List<Color> anglers, double size) async {
  final r = ui.PictureRecorder();
  final c = Canvas(r)
    ..translate(size / 2, size / 2)
    ..scale(size / 64);
  paintVehicle(c, by, anglers);
  final p = r.endRecording(), i = await p.toImage(size.round(), size.round());
  final b = await i.toByteData(format: ui.ImageByteFormat.png);
  i.dispose();
  p.dispose();
  return b!.buffer.asUint8List();
}
