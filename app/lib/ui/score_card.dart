import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../core/replay_link.dart';
import '../core/score_card.dart';

/// The score card picture sent with a replay link (docs/replay.md): the
/// final score and the day's route, so the message itself is the teaser
/// before Matt taps through to the replay. Same look as the replay page:
/// the logger's style guide (docs/art-direction.md).
const _bg = Color(0xFF12171A);
const _slate = Color(0xFF1E262B);
const _ink = Color(0xFFF8FAFC);
const _mute = Color(0xFF9FB0B8);
const _gold = Color(0xFFD4AF37);
const _char = Color(0xFF14191D);

/// Angler colours by position, as on the replay page: the logger's buttons
/// first, lighter than on the logger so they read on slate and under dark writing.
const _colours = [
  Color(0xFFA97FE8),
  Color(0xFF4FB8EC),
  Color(0xFFF1C40F),
  Color(0xFFE91E63),
  Color(0xFFFF5722),
  Color(0xFF009688),
];
Color _col(int i) => _colours[i % _colours.length];

const double _size = 1080;

/// A 1080×1080 PNG of [s]'s final score. [day] is the title ("Sunday 13 December"),
/// [sub] the line under it.
Future<Uint8List> renderScoreCard(ReplaySession s, {required String day, required String sub}) async {
  final sum = summarise(s);
  final rec = ui.PictureRecorder();
  final c = Canvas(rec, const Rect.fromLTWH(0, 0, _size, _size));
  c.drawRect(const Rect.fromLTWH(0, 0, _size, _size), Paint()..color = _bg);

  _text(c, day, const Offset(_size / 2, 56), size: 64, weight: 600, colour: _ink);
  _text(c, sub, const Offset(_size / 2, 140), size: 34, weight: 400, colour: _mute);

  // The scoreboard.
  const board = Rect.fromLTWH(50, 210, _size - 100, 330);
  final rr = RRect.fromRectAndRadius(board, const Radius.circular(36));
  c.drawRRect(rr, Paint()..color = _slate);
  c.drawRRect(rr, Paint()..color = _gold..style = PaintingStyle.stroke..strokeWidth = 4);
  final n = sum.anglers.length;
  final xs = n == 2 ? [board.left + 190, board.right - 190] : [for (var i = 0; i < n; i++) board.left + board.width * (i + .5) / n];
  final numSize = n <= 2 ? 200.0 : (n == 3 ? 150.0 : 110.0);
  for (var i = 0; i < n; i++) {
    final name = sum.anglers[i];
    final tag = _layout(name, size: 44, weight: 600, colour: _char, maxWidth: n == 2 ? 300 : board.width / n - 40);
    final w = tag.width + 70, h = 64.0;
    _ribbon(c, Rect.fromLTWH(xs[i] - w / 2, board.top + 34, w, h), _col(i));
    tag.paint(c, Offset(xs[i] - tag.width / 2, board.top + 34 + (h - tag.height) / 2));
    _outlined(c, '${sum.scores[i]}', Offset(xs[i], board.top + 112), numSize, _col(i));
  }
  if (n == 2) {
    _text(c, '–', Offset(_size / 2, board.top + 150), size: 120, weight: 700, colour: _mute);
  }

  // The result.
  _text(c, sum.headline, const Offset(_size / 2, 572), size: 70, weight: 700, colour: sum.winner >= 0 ? _col(sum.winner) : _ink);

  // The day's route, with a glow where each fish came in.
  _route(c, s, const Rect.fromLTWH(90, 680, _size - 180, 280));

  _text(c, 'Tap the link to watch the replay', const Offset(_size / 2, 992), size: 36, weight: 600, colour: _gold);

  final img = await rec.endRecording().toImage(_size.toInt(), _size.toInt());
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return data!.buffer.asUint8List();
}

TextPainter _layout(String t, {required double size, required int weight, required Color colour, double maxWidth = _size - 80, Paint? foreground}) {
  final style = TextStyle(
    fontFamily: 'Fredoka',
    fontSize: size,
    fontVariations: [FontVariation('wght', weight.toDouble())],
    color: foreground == null ? colour : null,
    foreground: foreground,
    height: 1.0,
  );
  return TextPainter(text: TextSpan(text: t, style: style), textDirection: TextDirection.ltr, maxLines: 1, ellipsis: '…')
    ..layout(maxWidth: maxWidth);
}

/// [t] centred on [top].dx, its top at [top].dy.
void _text(Canvas c, String t, Offset top, {required double size, required int weight, required Color colour}) {
  final p = _layout(t, size: size, weight: weight, colour: colour);
  p.paint(c, Offset(top.dx - p.width / 2, top.dy));
}

/// Big digits with a charcoal outline, like the logger's.
void _outlined(Canvas c, String t, Offset top, double size, Color colour) {
  final stroke = _layout(t, size: size, weight: 700, colour: colour,
      foreground: Paint()..style = PaintingStyle.stroke..strokeWidth = size / 12..strokeJoin = StrokeJoin.round..color = _char);
  final fill = _layout(t, size: size, weight: 700, colour: _ink);
  stroke.paint(c, Offset(top.dx - stroke.width / 2, top.dy));
  fill.paint(c, Offset(top.dx - fill.width / 2, top.dy));
}

void _ribbon(Canvas c, Rect r, Color colour) {
  final notch = r.width * .06;
  final path = Path()
    ..moveTo(r.left, r.top)
    ..lineTo(r.right, r.top)
    ..lineTo(r.right - notch, r.center.dy)
    ..lineTo(r.right, r.bottom)
    ..lineTo(r.left, r.bottom)
    ..lineTo(r.left + notch, r.center.dy)
    ..close();
  c.drawPath(path, Paint()..color = colour);
}

void _route(Canvas c, ReplaySession s, Rect box) {
  final pts = s.points;
  if (pts.length < 2) return;
  Offset merc(double lat, double lon) => Offset(
        (lon + 180) / 360,
        (1 - math.log(math.tan(math.pi / 4 + lat * math.pi / 360)) / math.pi) / 2,
      );
  final m = [for (final p in pts) merc(p.lat, p.lon)];
  var x0 = m.first.dx, x1 = x0, y0 = m.first.dy, y1 = y0;
  for (final q in m) {
    x0 = math.min(x0, q.dx);
    x1 = math.max(x1, q.dx);
    y0 = math.min(y0, q.dy);
    y1 = math.max(y1, q.dy);
  }
  final k = math.min(box.width / math.max(x1 - x0, 1e-9), box.height / math.max(y1 - y0, 1e-9));
  Offset px(Offset q) => Offset(box.center.dx + (q.dx - (x0 + x1) / 2) * k, box.center.dy + (q.dy - (y0 + y1) / 2) * k);

  // Glows first, under the route.
  for (final ct in s.catches) {
    var best = 0;
    for (var i = 1; i < pts.length; i++) {
      if ((pts[i].time.difference(ct.time)).abs() < (pts[best].time.difference(ct.time)).abs()) best = i;
    }
    final o = px(m[best]);
    final col = _col(ct.angler);
    c.drawCircle(
      o,
      46,
      Paint()
        ..shader = ui.Gradient.radial(o, 46, [col.withValues(alpha: .75), col.withValues(alpha: 0)]),
    );
  }
  final path = Path()..moveTo(px(m.first).dx, px(m.first).dy);
  for (final q in m.skip(1)) {
    final o = px(q);
    path.lineTo(o.dx, o.dy);
  }
  c.drawPath(path, Paint()..color = _char.withValues(alpha: .8)..style = PaintingStyle.stroke..strokeWidth = 9..strokeJoin = StrokeJoin.round..strokeCap = StrokeCap.round);
  c.drawPath(path, Paint()..color = _ink.withValues(alpha: .9)..style = PaintingStyle.stroke..strokeWidth = 4..strokeJoin = StrokeJoin.round..strokeCap = StrokeCap.round);
}
