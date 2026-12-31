import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/log_csv.dart';
import '../core/replay_camera.dart';
import '../core/trips.dart';
import '../core/ways.dart';

/// Where a playing replay's picture is: everywhere they fished, a box round
/// what the picture shows, and them. A drive isn't in it, unless that's all
/// there was.
class MiniMap extends StatelessWidget {
  const MiniMap(
      {super.key,
      required this.track,
      required this.ways,
      required this.time,
      required this.camera,
      required this.size,
      required this.bottom});

  /// Where it goes on the map.
  static const area = Rect.fromLTWH(12, 108, 72, 88);

  final List<TrackPoint> track;
  final List<Way> ways;
  final ValueNotifier<int> time;
  final ReplayCamera? camera;
  final Size size; // of the map
  final double bottom; // how much of it is covered

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
            color: const Color(0xCC14191D),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFF8F1D4), width: 1.5)),
        child: RepaintBoundary(child: CustomPaint(painter: _MiniPainter(this))),
      );
}

class _MiniPainter extends CustomPainter {
  _MiniPainter(this.map) : super(repaint: map.time);
  final MiniMap map;

  Path? _way;
  late double _k, _dx, _dy;

  void _fit(Size size) {
    if (_way != null) return;
    final pts = map.track;
    final by = [for (final p in pts) map.ways.isEmpty ? By.boat : wayAt(map.ways, p.t)];
    final some = by.any((b) => b != By.car);
    var x0 = double.infinity, y0 = double.infinity, x1 = double.negativeInfinity, y1 = double.negativeInfinity;
    for (var i = 0; i < pts.length; i++) {
      if (some && by[i] == By.car) continue;
      final x = mercatorX(pts[i].lon), y = mercatorY(pts[i].lat);
      x0 = math.min(x0, x);
      x1 = math.max(x1, x);
      y0 = math.min(y0, y);
      y1 = math.max(y1, y);
    }
    const edge = 9.0;
    _k = math.min((size.width - 2 * edge) / math.max(1e-9, x1 - x0), (size.height - 2 * edge) / math.max(1e-9, y1 - y0));
    _dx = size.width / 2 - (x0 + x1) / 2 * _k;
    _dy = size.height / 2 - (y0 + y1) / 2 * _k;
    final way = _way = Path();
    Offset? last;
    for (final p in pts) {
      final o = _at(p.lat, p.lon);
      if (last == null) {
        way.moveTo(o.dx, o.dy);
      } else if ((o - last).distance < 1) {
        continue;
      } else {
        way.lineTo(o.dx, o.dy);
      }
      last = o;
    }
  }

  Offset _at(double lat, double lon) => Offset(mercatorX(lon) * _k + _dx, mercatorY(lat) * _k + _dy);

  @override
  void paint(Canvas canvas, Size size) {
    if (map.track.isEmpty) return;
    _fit(size);
    canvas.clipRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10)));
    Paint line(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(_way!, line(Colors.white70, 1));
    final c = map.camera;
    if (c != null) {
      double x(double px) => ((px - map.size.width / 2) / c.k + c.x) * _k + _dx;
      double y(double px) => ((px - map.size.height / 2) / c.k + c.y) * _k + _dy;
      final whole = Rect.fromLTRB(x(0), y(60), x(map.size.width), y(map.size.height - map.bottom));
      final seen = Rect.fromCenter(center: whole.center, width: math.max(8, whole.width), height: math.max(8, whole.height));
      final box = seen.intersect((Offset.zero & size).deflate(3));
      if (box.width > 0 && box.height > 0) canvas.drawRect(box, line(const Color(0xFFF2B632), 1.8));
    }
    final p = positionAt(map.track, map.time.value);
    if (p != null) {
      final o = _at(p.$1, p.$2);
      canvas.drawCircle(o, 3.6, Paint()..color = const Color(0xFF14191D));
      canvas.drawCircle(o, 2.6, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_MiniPainter old) =>
      old.map.camera != map.camera || old.map.track != map.track || old.map.ways != map.ways || old.map.size != map.size;
}
