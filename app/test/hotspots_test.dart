import 'dart:ui' as ui;

import 'package:catch_log/ui/hotspots.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

double _hue(Color c) => HSVColor.fromColor(c.withValues(alpha: 1)).hue;

/// The colours of fish at [at], [kHotMetres] px to the edge of each.
Future<Color Function(int, int)> _paint(List<(Offset, double)> at) async {
  final rec = ui.PictureRecorder();
  paintHotspots(Canvas(rec), const Size(400, 400), at, 1);
  final img = await rec.endRecording().toImage(400, 400);
  final b = (await img.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
  return (x, y) {
    final i = (y * 400 + x) * 4;
    return Color.fromARGB(b.getUint8(i + 3), b.getUint8(i), b.getUint8(i + 1), b.getUint8(i + 2));
  };
}

void main() {
  test('one fish is green, and each on top of it is the same step towards red', () {
    expect([for (var n = 1; n <= 7; n++) _hue(hotColor(n.toDouble())).round() % 360], [120, 90, 60, 30, 0, 0, 0]);
    expect(hotColor(1).a, closeTo(kHotOpacity, .01));
    expect(hotColor(.5).a, closeTo(kHotOpacity / 2, .01));
    expect(hotColor(0).a, 0);
  });

  test('a fish fades from its middle to nothing at its edge', () {
    expect(hotAmount(0), 1);
    expect(hotAmount(1), 0);
    for (var d = 0.0; d < 1; d += .1) {
      expect(hotAmount(d + .1), lessThan(hotAmount(d)));
    }
  });

  test('where fish overlap they add up, whoever caught them', () async {
    const o = Offset(200, 200);
    var px = await _paint([(o, 1)]);
    expect(_hue(px(200, 200)), closeTo(120, 3));
    expect(px(200, 200).a, closeTo(kHotOpacity, .02));
    expect(px(230, 200).a, inExclusiveRange(kHotOpacity * .25, kHotOpacity * .85));
    expect(px(281, 200).a, 0);
    px = await _paint([(o, 1), (o, 1), (o, 1)]);
    expect(_hue(px(200, 200)), closeTo(60, 3));
    expect(_hue(px(250, 200)), closeTo(120, 3), reason: 'green at the rim');
    // side by side: one blob, warmer between them than one fish alone
    px = await _paint([(const Offset(178, 200), 1), (const Offset(222, 200), 1)]);
    expect(_hue(px(200, 200)), lessThan(112));
    expect((await _paint([(o, 0)]))(200, 200).a, 0);
  });

  test("the live map's layer has the same scale", () {
    // MapLibre's sum at the middle of one fish is its curve's height times the intensity
    expect(0.3989422804 * hotIntensity(), closeTo(1 / kHotTop, 1e-6));
    expect(hotRamp().sublist(3), hasLength(2 * (kHotTop + 1)));
    final r = hotRadius(-37.8);
    expect(r[4], kHotLeastPx);
    expect(r[3], inInclusiveRange(10, 20));
  });

  test('with every trip together red starts at ten, or higher once a spot passes that', () {
    (double, double) at(double m) => (-37.8 + m / 111195, 149);
    expect(allTimeTop([]), 10);
    expect(allTimeTop([for (var i = 0; i < 8; i++) at(0)]), 10);
    expect(allTimeTop([for (var i = 0; i < 30; i++) at(i * 200)]), 10, reason: 'apart, they never add up');
    expect(allTimeTop([for (var i = 0; i < 12; i++) at(0)]), 15);
    expect([for (final n in [1.0, 5.5, 10.0]) _hue(hotColor(n, 10)).round()], [120, 60, 0]);
    expect(0.3989422804 * hotIntensity(10), closeTo(.1, 1e-6));
    expect(hotRamp(10).last, hotRamp().last, reason: 'the same red');
  });

  test('a whole tablet of fish still fits in one mesh', () {
    paintHotspots(Canvas(ui.PictureRecorder()), const Size(2000, 1400), [(const Offset(1000, 700), 1)], 30);
  });
}
