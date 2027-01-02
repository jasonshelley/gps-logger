import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import '../core/commentary.dart';
import '../core/geo.dart';

/// The bottom at a place, read from the same picture the review shows there
/// (assets/review/beds.json, tools/make_review_bed.py). Null where there's none.
Future<Bottom?> bottomAt(String beds, GeoBounds b, DateTime when) async {
  (String, List<double>)? best;
  var least = double.infinity;
  for (final j in jsonDecode(beds) as List) {
    final box = [for (final x in j['box'] as List) (x as num).toDouble()]; // west, south, east, north
    if (b.centerLon < box[0] || b.centerLon > box[2] || b.centerLat < box[1] || b.centerLat > box[3]) continue;
    // the nearest in time, as on the page: sand moves
    final from = DateTime.parse('${j['from']}-01'), to = DateTime.parse('${j['to']}-28');
    final away = when.isBefore(from) ? from.difference(when).inDays : math.max(0, when.difference(to).inDays);
    if (away < least) (best, least) = ((j['src'] as String, box), away.toDouble());
  }
  if (best == null) return null;
  final (src, box) = best;
  final data = await rootBundle.load('assets/review/$src');
  final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
  final image = (await codec.getNextFrame()).image;
  final int w = image.width, h = image.height;
  final px = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
  image.dispose();
  codec.dispose();
  return (lat, lon) {
    final int x = ((lon - box[0]) / (box[2] - box[0]) * w).floor(), y = ((box[3] - lat) / (box[3] - box[1]) * h).floor();
    if (x < 0 || y < 0 || x >= w || y >= h) return null;
    final at = (y * w + x) * 4;
    return px.getUint8(at + 3) < 128 ? null : paleness(px.getUint8(at + 1));
  };
}

/// 0 the deepest to 1 the palest sand, from a pixel's green: the picture's
/// colours run through these four (RAMP in tools/make_review_bed.py).
double paleness(int green) {
  const ramp = [18, 64, 128, 222];
  for (var i = 0; i < 3; i++) {
    if (green <= ramp[i + 1]) return math.max(0, (i + (green - ramp[i]) / (ramp[i + 1] - ramp[i])) / 3);
  }
  return 1;
}
