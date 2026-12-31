import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../core/geo.dart';

/// Hotspots, the same in every replay (Jason, 2026-12-30): each fish, whoever
/// caught it, adds the same soft round amount to one sum, 1 at its middle and
/// nothing past its edge. The sum at each place picks the colour from a fixed
/// scale: green for one fish, by even steps of hue to red for [kHotTop] or
/// more. The TV review (assets/review/index.html, HOT) and the replay page
/// have the same numbers.
const double kHotMetres = 75; // from the middle to the edge, on the water
const double kHotLeastPx = 30; // but never smaller than this on screen
const int kHotTop = 5;

/// Where red starts with every trip's fish together, at the least: five in one
/// place is a good session, but an ordinary spot after a few years.
const int kHotTopAllTime = 10;
const double kHotOpacity = 0.55;

/// How much a fish adds [d] of the way from its middle to its edge. Nearly
/// MapLibre's own heatmap curve, brought down to nothing at the edge.
double hotAmount(double d) => d >= 1 ? 0 : (math.exp(-4.5 * d * d) - _low) / (1 - _low);
final double _low = math.exp(-4.5);

/// The colour where the fish add up to [sum], with red from [top].
Color hotColor(double sum, [int top = kHotTop]) {
  final hue = 120 * (1 - ((sum - 1) / (top - 1)).clamp(0.0, 1.0));
  return HSLColor.fromAHSL(kHotOpacity * sum.clamp(0.0, 1.0), hue, 0.9, 0.5).toColor();
}

final _scales = <int, Int32List>{};
Int32List _scaleTo(int top) => _scales.putIfAbsent(
    top, () => Int32List.fromList([for (var i = 0; i <= top * 32; i++) hotColor(i / 32, top).toARGB32()]));

/// Where red starts for every trip's fish, at [at] (lat, lon): [kHotTopAllTime],
/// then in fives, so that only the very best spots are ever full red.
int allTimeTop(List<(double, double)> at) {
  var most = 0.0;
  for (final (lat, lon) in at) {
    var sum = 0.0;
    for (final (la, lo) in at) {
      // nothing further off than this reaches, and it saves the sums
      if ((la - lat).abs() * 111000 < kHotMetres) sum += hotAmount(haversineM(lat, lon, la, lo) / kHotMetres);
    }
    most = math.max(most, sum);
  }
  return math.max(kHotTopAllTime, (most / 5).ceil() * 5);
}

/// Draws the hotspots of fish at [at] (each with how much of it shows, 0 to 1).
///
/// A mesh of small squares coloured at their corners: unlike a picture made
/// from pixels, it's ready in the same frame.
void paintHotspots(Canvas canvas, Size size, List<(Offset, double)> fish, double pxPerM, {int top = kHotTop}) {
  final scale = _scaleTo(top);
  final r = math.max(kHotMetres * pxPerM, kHotLeastPx), all = Offset.zero & size;
  final near = [for (final f in fish) if (f.$2 > 0 && all.inflate(r).contains(f.$1)) f];
  if (near.isEmpty) return;
  // at most 65,535 corners can be numbered
  final step = math.max(5.0, math.sqrt(size.width * size.height / 50000));
  final nx = (size.width / step).ceil() + 1, ny = (size.height / step).ceil() + 1;
  final sum = Float32List(nx * ny);
  for (final (o, w) in near) {
    final x1 = math.min(nx - 1, ((o.dx + r) / step).floor()), y1 = math.min(ny - 1, ((o.dy + r) / step).floor());
    for (var y = math.max(0, ((o.dy - r) / step).ceil()); y <= y1; y++) {
      for (var x = math.max(0, ((o.dx - r) / step).ceil()); x <= x1; x++) {
        final dx = x * step - o.dx, dy = y * step - o.dy;
        sum[y * nx + x] += w * hotAmount(math.sqrt(dx * dx + dy * dy) / r);
      }
    }
  }
  final number = Int32List(nx * ny), xy = <double>[], colours = <int>[], corners = <int>[];
  int corner(int i) {
    if (number[i] == 0) {
      xy
        ..add((i % nx) * step)
        ..add((i ~/ nx) * step);
      colours.add(scale[(sum[i] * 32).round().clamp(0, scale.length - 1)]);
      number[i] = colours.length;
    }
    return number[i] - 1;
  }

  for (var y = 0; y < ny - 1; y++) {
    for (var x = 0; x < nx - 1; x++) {
      final a = y * nx + x, b = a + 1, c = a + nx, d = c + 1;
      if (sum[a] + sum[b] + sum[c] + sum[d] <= 0) continue;
      final p = corner(a), q = corner(b), s = corner(c), t = corner(d);
      corners.addAll([p, q, s, q, t, s]);
    }
  }
  if (corners.isEmpty) return;
  final mesh = ui.Vertices.raw(ui.VertexMode.triangles, Float32List.fromList(xy),
      colors: Int32List.fromList(colours), indices: Uint16List.fromList(corners));
  canvas.drawVertices(mesh, BlendMode.dst, Paint());
  mesh.dispose();
}

// ---- The same as a layer of the live map ----

/// MapLibre adds each point up as weight x intensity x this at its middle.
const double _gauss = 0.3989422804014327;
double hotIntensity([int top = kHotTop]) => 1 / _gauss / top;

/// The colour by MapLibre's sum, which this scale takes from 0 to 1.
List<Object> hotRamp([int top = kHotTop]) => [
      'interpolate', ['linear'], ['heatmap-density'], //
      for (var n = 0; n <= top; n++) ...[n / top, _rgba(hotColor(n.toDouble(), top))],
    ];
String _rgba(Color c) =>
    'rgba(${(c.r * 255).round()},${(c.g * 255).round()},${(c.b * 255).round()},${c.a.toStringAsFixed(2)})';

/// How far a fish reaches, in pixels, by the map's zoom.
List<Object> hotRadius(double lat) {
  double px(double zoom) => kHotMetres * 512 * math.pow(2, zoom) / (40075016 * math.cos(lat * math.pi / 180));
  final least = math.log(kHotLeastPx / px(0)) / math.ln2;
  return ['interpolate', ['exponential', 2], ['zoom'], least, kHotLeastPx, 22, px(22)];
}
