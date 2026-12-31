import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/drifts.dart';
import '../core/log_csv.dart';
import '../core/replay_camera.dart';
import '../core/trips.dart';
import '../core/ways.dart';
import '../data/repository.dart';
import 'hotspots.dart';
import 'theme.dart';
import 'vehicles.dart';

/// Dots: 5 px across with their dark edge, 10 to 20 px apart on screen.
const double kDotPx = 3.5;
const double kDotEdge = 0.75;
const double kDotGap = 10;

/// The square the boat, the car and the walkers are drawn in, close up.
const double kVehiclePx = 36;

/// Everything marked on the map is smaller the wider the view (Jason,
/// 2026-12-30: "as the icons don't scale with zoom, they are much too big"),
/// down to this much of its size close up. A catch stays big enough to tap.
const double kLeastMark = 0.55, kLeastCatch = 0.7;
const double _markAt1 = 0.7; // at one px to the metre

/// How big the marks are at [pxPerM].
double markSize(double pxPerM, [double least = kLeastMark]) => (_markAt1 * math.sqrt(pxPerM)).clamp(least, 1.0);

/// The same for a layer of the map: [px] close up, by its zoom.
List<Object> markPx(double px, double lat, [double least = kLeastMark]) {
  double zoom(double f) =>
      math.log(math.pow(f / _markAt1, 2) * 40075016 * math.cos(lat * math.pi / 180) / 512) / math.ln2;
  return ['interpolate', ['exponential', math.sqrt2], ['zoom'], zoom(least), px * least, zoom(1), px];
}

/// The zoom from which every dot shows. Each zoom out from there drops half.
const int kDotZoom = 17;

/// The dark outline under the route and around the pins, so the speed colours
/// stand out on dark water and light sand alike.
const kTrackOutline = Color(0xFF0F172A);

/// The part of the track still to come. The same on the page and the TV.
const kTrackAhead = Color(0xFFFFFFFF);
const double kTrackAheadOpacity = 0.4;

/// The gap in metres that is [kDotGap] px at zoom [kDotZoom].
double dotStepM(double lat) => kDotGap * 40075016 * math.cos(lat * math.pi / 180) / 512 / (1 << kDotZoom);

const _speedStep = 1.5; // km/h a colour
final List<Color> _speedColors = [
  for (var i = 0; i * _speedStep <= speedRamp.last.$1 + _speedStep; i++) _speedColor(i * _speedStep)
];
Color _speedColor(double kmh) {
  for (var i = 1; i < speedRamp.length; i++) {
    final (b, cb) = speedRamp[i];
    final (a, ca) = speedRamp[i - 1];
    if (kmh <= b) return Color.lerp(ca, cb, (kmh - a) / (b - a))!;
  }
  return speedRamp.last.$2;
}

int _bucket(double? kmh) => ((kmh ?? 0) / _speedStep).round().clamp(0, _speedColors.length - 1);

/// A drift with no fish on it, and one where they're level (Jason, 2026-12-30:
/// "grey for no catches, and orange for a tie").
const kDriftNone = Color(0xFFA9B2B8), kDriftTie = Color(0xFFFF9800);

/// The line for a stretch on foot. Not a speed colour: walking pace is the
/// purple and blue that a drift has for the two anglers.
const kWalk = Color(0xFFFFF4D6);

/// An angler's colour for a drift, light enough to show on a satellite picture.
Color driftColor(String angler) {
  final c = anglerColor(angler);
  return c.computeLuminance() < 0.2 ? Color.lerp(c, Colors.white, 0.35)! : c;
}

/// Points on the map in time order: where, when, and which speed colour.
class _Points {
  _Points(this.x, this.y, this.t, this.c);
  final Float64List x, y;
  final Int64List t;
  final Uint8List c;
  int get length => t.length;
}

/// A trip's track, ready to be drawn over the map by [ReplayTrackPainter].
class ReplayTrack {
  ReplayTrack(this.data, List<Drift> drifts, List<TrackDot> dots, {List<List<int>> walks = const []})
      : _drifts = drifts,
        _walks = [
          for (final l in walks)
            _Points(
              Float64List.fromList([for (final i in l) mercatorX(data.track[i].lon)]),
              Float64List.fromList([for (final i in l) mercatorY(data.track[i].lat)]),
              Int64List.fromList([for (final i in l) data.track[i].t]),
              Uint8List(l.length),
            )
        ],
        _lines = [
          for (final d in drifts)
            _Points(
              Float64List.fromList([for (var i = d.i0; i <= d.i1; i++) mercatorX(data.track[i].lon)]),
              Float64List.fromList([for (var i = d.i0; i <= d.i1; i++) mercatorY(data.track[i].lat)]),
              Int64List.fromList([for (var i = d.i0; i <= d.i1; i++) data.track[i].t]),
              Uint8List(d.i1 - d.i0 + 1),
            )
        ],
        _dots = _Points(
          Float64List.fromList([for (final d in dots) mercatorX(d.lon)]),
          Float64List.fromList([for (final d in dots) mercatorY(d.lat)]),
          Int64List.fromList([for (final d in dots) d.t]),
          Uint8List.fromList([for (final d in dots) _bucket(d.speedKmh)]),
        ),
        _levels = Uint8List.fromList([for (final d in dots) d.level]);

  final TripData data;
  late final _fish = [
    for (final c in data.catches)
      if (c.event.t != null) (t: c.event.t!, drift: driftAt(_drifts, c.event.t!), angler: c.angler)
  ];

  List<Color>? _tints;
  int _tintsAt = -1;

  /// The colour of each drift: whoever is ahead on it by [now] (null for the
  /// whole trip), grey for no fish yet, orange when level.
  List<Color> driftColors([int? now]) {
    final seen = now == null ? _fish.length : _fish.where((f) => f.t <= now).length;
    if (_tints != null && _tintsAt == seen) return _tints!;
    final n = [for (final _ in _drifts) <String, int>{}];
    for (final f in _fish) {
      if (f.drift >= 0 && (now == null || f.t <= now)) n[f.drift].update(f.angler, (v) => v + 1, ifAbsent: () => 1);
    }
    _tintsAt = seen;
    return _tints = [
      for (final m in n)
        () {
          if (m.isEmpty) return kDriftNone;
          final most = m.values.reduce(math.max), who = [for (final e in m.entries) if (e.value == most) e.key];
          return who.length > 1 ? kDriftTie : driftColor(who.single);
        }()
    ];
  }

  /// The first two anglers' colours, for the boat's dots and the walkers.
  late final crew = [for (final n in tripAnglers(data.trip.stats.catchesByAngler).take(2)) anglerColor(n)];

  double _heading = 0;

  /// The replay's speed (trip time per screen time), for how fast they turn.
  int speed = 60;
  int? _headingT;
  int _side = 0; // of the way they drift: 1 to the right, -1 to the left
  double _sway = 0;

  /// Which way they face at [t], in radians clockwise from east. On a drift
  /// they lie side on to the way they go, on whichever side is less of a turn,
  /// and sway a little (Jason, 2026-12-30: "We generally drift side on rather
  /// than front on, and the boat tends to wiggle around a little bit"). It all
  /// goes by the trip's time, so it stops when the replay does.
  double heading(int t) {
    // the time since the last look, on screen; a jump turns at once
    final dt = _headingT == null ? -1.0 : (t - _headingT!) / 1000 / speed;
    final smooth = dt >= 0 && dt < 0.5;
    _headingT = t;
    final l = _lines.where((l) => l.t.first <= t && t <= l.t.last).firstOrNull;
    var h = headingAt(data.track, t, drifting: l != null, last: double.nan, from: l?.t.first, to: l?.t.last);
    if (l == null) {
      _side = 0;
    } else if (!h.isNaN) {
      if (_side == 0 || !smooth) _side = math.sin(_heading - h) >= 0 ? 1 : -1;
      h += _side * math.pi / 2;
    }
    if (!h.isNaN) {
      final e = math.atan2(math.sin(h - _heading), math.cos(h - _heading));
      _heading += e * (smooth ? math.min(1, dt * (l == null ? 4 : 2)) : 1);
    }
    _sway += ((l == null ? 0 : 1) - _sway) * (smooth ? math.min(1, dt * 2) : 1);
    final a = (t - data.track.first.t) / 1000 / speed * 2 * math.pi;
    return _heading + _sway * (0.1 * math.sin(a / 5) + 0.05 * math.sin(a / 2.9 + 1));
  }

  final List<Drift> _drifts;
  final List<_Points> _lines; // one for each drift
  final List<_Points> _walks; // and for each stretch on foot
  final _Points _dots;
  final Uint8List _levels;

  // The lines, the drifts and then the walks, with only as many points as show at a scale, per doubling of it.
  final _thinned = <int, List<_Points>>{};
  List<_Points> _linesAt(double k) => _thinned.putIfAbsent((math.log(k) / math.ln2).floor(), () {
        final gap = 1 / math.pow(2, (math.log(k) / math.ln2).floor());
        return [for (final l in [..._lines, ..._walks]) _thin(l, gap)];
      });

  static _Points _thin(_Points l, double gap) {
    final keep = <int>[];
    for (var i = 0; i < l.length; i++) {
      if (keep.isNotEmpty && i < l.length - 1) {
        final dx = l.x[i] - l.x[keep.last], dy = l.y[i] - l.y[keep.last];
        if (dx * dx + dy * dy < gap * gap) continue;
      }
      keep.add(i);
    }
    return _Points(Float64List.fromList([for (final i in keep) l.x[i]]), Float64List.fromList([for (final i in keep) l.y[i]]),
        Int64List.fromList([for (final i in keep) l.t[i]]), Uint8List.fromList([for (final i in keep) l.c[i]]));
  }

  /// Works out the lines for every scale from [a] to [b] ahead of a zoom.
  void prepare(double a, double b) {
    for (var k = math.min(a, b); k < math.max(a, b) * 2; k *= 2) {
      _linesAt(k);
    }
  }
}

/// How long, in trip time, a fresh fish takes to reach its full colour.
const int _soakMs = 30000;

/// A look at the track, and how solid it is.
typedef TrackLook = ({ReplayCamera camera, double dotLevel, double opacity});

/// The lowest level of dot that shows with the map at rest at [zoom].
double dotLevelAt(double zoom) => math.max(0, kDotZoom - zoom.floor()).toDouble();

/// Fish for the hotspots, by where they are in the world and when they show,
/// and where on the scale red starts.
class Heat {
  Heat(List<(CatchEvent, int)> fish, this.top)
      : x = Float64List.fromList([for (final (c, _) in fish) mercatorX(c.lon!)]),
        y = Float64List.fromList([for (final (c, _) in fish) mercatorY(c.lat!)]),
        t = Int64List.fromList([for (final (_, t) in fish) t]);
  final Float64List x, y;
  final Int64List t;
  final int top;
}

/// Draws the track, the catches and the boat of a replay at a moment.
///
/// The map under it only shows the land and water, so nothing on the map
/// changes while the boat moves, and the dots and lines keep their size while a
/// picture of the map grows under them.
class ReplayTrackPainter extends CustomPainter {
  ReplayTrackPainter({required this.track, required this.heat, this.ways = const [], required this.time, required this.looks, required Listenable repaint})
      : super(repaint: repaint);

  final ReplayTrack track;
  final Heat heat;
  final List<Way> ways;
  final ValueGetter<int> time;
  final ValueGetter<List<TrackLook>> looks;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    for (final l in looks()) {
      if (l.opacity <= 0) continue;
      final fade = l.opacity < 1;
      if (fade) canvas.saveLayer(Offset.zero & size, Paint()..color = Color.fromRGBO(0, 0, 0, l.opacity));
      _paint(canvas, size, l.camera, l.dotLevel, time());
      if (fade) canvas.restore();
    }
  }

  void _paint(Canvas canvas, Size size, ReplayCamera cam, double dotLevel, int now) {
    final w = size.width, h = size.height, k = cam.k;
    double sx(double x) => (x - cam.x) * k + w / 2;
    double sy(double y) => (y - cam.y) * k + h / 2;
    const m = 12.0; // room for a line's width off the edge
    bool off(double ax, double ay, double bx, double by) =>
        (ax < -m && bx < -m) || (ay < -m && by < -m) || (ax > w + m && bx > w + m) || (ay > h + m && by > h + m);

    // the hotspots, under everything
    final pxPerM = k / (40075016 * math.cos(cam.lat * math.pi / 180));
    paintHotspots(
        canvas,
        size,
        [
          for (var i = 0; i < heat.t.length; i++)
            if (heat.t[i] <= now)
              (
                Offset(sx(heat.x[i]), sy(heat.y[i])),
                // soaks in over half a minute of the trip, about half a second at 60x
                ((now - heat.t[i]) / _soakMs).clamp(0.0, 1.0),
              )
        ],
        pxPerM,
        top: heat.top);

    // the drifts and the stretches on foot, as lines
    final ahead = ui.Path(), edge = ui.Path();
    final colours = <Color, ui.Path>{};
    final tints = track.driftColors(now);
    for (final (n, l) in track._linesAt(k).indexed) {
      final p = colours.putIfAbsent(n < tints.length ? tints[n] : kWalk, ui.Path.new);
      int? pen; // 1 is what's been drawn, -1 what's still to come
      for (var i = 1; i < l.length; i++) {
        final ax = sx(l.x[i - 1]), ay = sy(l.y[i - 1]);
        var bx = sx(l.x[i]), by = sy(l.y[i]);
        if (off(ax, ay, bx, by)) {
          pen = null;
          continue;
        }
        if (l.t[i - 1] >= now) {
          if (pen != -1) ahead.moveTo(ax, ay);
          ahead.lineTo(bx, by);
          pen = -1;
          continue;
        }
        if (l.t[i] > now) {
          // up to the boat, part of the way to the next point
          final f = (now - l.t[i - 1]) / (l.t[i] - l.t[i - 1]);
          final ex = bx, ey = by;
          bx = ax + (bx - ax) * f;
          by = ay + (by - ay) * f;
          // on foot the points between were passed over, so right to where they are
          final at = n < tints.length ? null : positionAt(track.data.track, now);
          if (at != null) (bx, by) = (sx(mercatorX(at.$2)), sy(mercatorY(at.$1)));
          ahead
            ..moveTo(bx, by)
            ..lineTo(ex, ey);
        }
        if (pen != 1) {
          edge.moveTo(ax, ay);
          p.moveTo(ax, ay);
        }
        edge.lineTo(bx, by);
        p.lineTo(bx, by);
        pen = l.t[i] > now ? -1 : 1;
      }
    }

    // everything else, as dots
    final d = track._dots, lowest = dotLevel.ceil();
    final aheadDots = <Offset>[], edgeDots = <Offset>[], faintDots = <Offset>[];
    final dots = <int, List<Offset>>{};
    for (var i = 0; i < d.length; i++) {
      final lv = track._levels[i];
      if (lv < lowest - 1) continue;
      final x = sx(d.x[i]), y = sy(d.y[i]);
      if (off(x, y, x, y)) continue;
      final o = Offset(x, y);
      if (lv < lowest) {
        // between two spacings, on the way in or out
        if (dotLevel < lowest) faintDots.add(o);
      } else if (d.t[i] > now) {
        aheadDots.add(o);
      } else {
        edgeDots.add(o);
        (dots[d.c[i]] ??= []).add(o);
      }
    }

    Paint stroke(Color c, double width) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final still = kTrackAhead.withValues(alpha: kTrackAheadOpacity);
    canvas.drawPath(ahead, stroke(still, 3));
    canvas.drawPoints(ui.PointMode.points, aheadDots, stroke(still, kDotPx));
    canvas.drawPoints(ui.PointMode.points, faintDots,
        stroke(kTrackAhead.withValues(alpha: kTrackAheadOpacity * (lowest - dotLevel)), kDotPx));
    canvas.drawPath(edge, stroke(kTrackOutline.withValues(alpha: 0.85), 7.5));
    colours.forEach((c, p) => canvas.drawPath(p, stroke(c, 4.5)));
    canvas.drawPoints(ui.PointMode.points, edgeDots, stroke(kTrackOutline, kDotPx + 2 * kDotEdge));
    dots.forEach((c, l) => canvas.drawPoints(ui.PointMode.points, l, stroke(_speedColors[c], kDotPx)));

    // the ends, the catches so far and the boat
    final z = markSize(pxPerM), zc = markSize(pxPerM, kLeastCatch);
    void disc(Offset o, double r, Color c) => canvas.drawCircle(o, r, Paint()..color = c);
    final pts = track.data.track;
    if (pts.isNotEmpty) {
      for (final (p, c) in [(pts.first, const Color(0xFF16A34A)), (pts.last, const Color(0xFFDC2626))]) {
        final o = Offset(sx(mercatorX(p.lon)), sy(mercatorY(p.lat)));
        disc(o, 8.5 * z, Colors.white);
        disc(o, 6 * z, c);
      }
    }
    for (final c in track.data.catches) {
      if (!c.event.hasPosition || (c.event.t ?? 0) > now) continue;
      final o = Offset(sx(mercatorX(c.event.lon!)), sy(mercatorY(c.event.lat!)));
      disc(o, 12 * zc, kTrackOutline.withValues(alpha: 0.8));
      disc(o, 11 * zc, Colors.white);
      disc(o, 8.5 * zc, anglerColor(c.angler));
    }
    final boat = positionAt(pts, now);
    if (boat != null) {
      final o = Offset(sx(mercatorX(boat.$2)), sy(mercatorY(boat.$1)));
      canvas
        ..save()
        ..translate(o.dx, o.dy)
        ..rotate(track.heading(now))
        ..scale(kVehiclePx * z / 64);
      paintVehicle(canvas, wayAt(ways, now), track.crew);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(ReplayTrackPainter old) => old.track != track || old.heat != heat || old.ways != ways;
}
