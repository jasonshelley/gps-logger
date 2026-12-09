import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/game.dart';
import 'lake_picture_sizes.dart';
import 'theme.dart';

// The cosy cabin look the app shares with the logger (docs/art-direction.md):
// the logger's pixel-art lake for the part of the day, Fredoka, white outlined
// numbers, and two materials with one job each: wood (planks, strips, the Sync
// button) with cream writing, and cream (name tags, coins) with brown writing.

const kWood = Color(0xFF8A5A34);
const kWoodDark = Color(0xFF6B4226);
const kWoodEdge = Color(0xFF3B2313);
const kWoodShadow = Color(0xFF2A180C);
const kCream = Color(0xFFFBECCB);
const kBrown = Color(0xFF4A2C17);
const kWarmBackground = Color(0xFFFBF7EF);
const kCardEdge = Color(0xFFEADFCB);
const kChip = Color(0xFFF3E6C8);
const kDayLabel = Color(0xFF8A5A34);

/// Fredoka (assets/fonts, a variable font) at [weight].
TextStyle fredoka(
  double size, {
  Color color = kBrown,
  FontWeight weight = FontWeight.w700,
  double? height,
  double? letterSpacing,
}) => TextStyle(
  fontFamily: 'Fredoka',
  fontSize: size,
  color: color,
  fontWeight: weight,
  fontVariations: [FontVariation('wght', weight.value.toDouble())],
  height: height,
  letterSpacing: letterSpacing,
);

/// Text drawn twice: an outline in [stroke], then the fill, with an optional hard shadow.
class OutlinedText extends StatelessWidget {
  const OutlinedText(
    this.text, {
    super.key,
    required this.style,
    this.stroke = Colors.black,
    this.strokeWidth = 4,
    this.shadow,
  });
  final String text;
  final TextStyle style;
  final Color stroke;
  final double strokeWidth;
  final Offset? shadow;

  @override
  Widget build(BuildContext context) {
    final outline = style.copyWith(
      foreground: Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeJoin = StrokeJoin.round
        ..color = stroke,
      color: null,
      shadows: shadow == null ? null : [Shadow(color: Colors.black54, offset: shadow!)],
    );
    return Stack(
      children: [
        Text(text, style: outline, maxLines: 1, softWrap: false),
        Text(text, style: style, maxLines: 1, softWrap: false),
      ],
    );
  }
}

/// A count in the logger's big digits: white, outlined in black, with a drop shadow.
class BigDigits extends StatelessWidget {
  const BigDigits(this.text, {super.key, this.size = 56});
  final String text;
  final double size;
  @override
  Widget build(BuildContext context) => OutlinedText(
    text,
    style: fredoka(size, color: Colors.white, height: 1.05),
    strokeWidth: size / 7,
    shadow: Offset(size / 28, size / 28),
  );
}

/// A cream name tag with a dot in the angler's colour, as on the logger.
class NameTag extends StatelessWidget {
  const NameTag(this.name, {super.key, this.size = 16});
  final String name;
  final double size;
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: size * 0.6, vertical: size * 0.08),
      decoration: BoxDecoration(
        color: kCream,
        border: Border.all(color: kBrown, width: 2),
        borderRadius: BorderRadius.circular(8),
        boxShadow: const [BoxShadow(color: kBrown, offset: Offset(0, 2))],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: size / 2,
            height: size / 2,
            decoration: BoxDecoration(color: anglerColor(name), shape: BoxShape.circle),
          ),
          SizedBox(width: size * 0.3),
          Flexible(
            child: Text(
              name.toUpperCase(),
              style: fredoka(size, height: 1.2),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// Wood: lighter at the top, with a dark edge and a hard shadow below.
BoxDecoration woodDecoration({double radius = 3, double border = 1, double shadow = 2}) => BoxDecoration(
  gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [kWood, kWoodDark]),
  border: Border.all(color: kWoodEdge, width: border),
  borderRadius: BorderRadius.circular(radius),
  boxShadow: shadow > 0 ? [BoxShadow(color: kWoodShadow, offset: Offset(0, shadow))] : null,
);

/// Cream writing outlined in dark brown, for wood.
class WoodText extends StatelessWidget {
  const WoodText(this.text, {super.key, this.size = 12});
  final String text;
  final double size;
  @override
  Widget build(BuildContext context) => OutlinedText(
    text,
    style: fredoka(size, color: kCream),
    stroke: kWoodEdge,
    strokeWidth: size / 4.5,
  );
}

/// A small wooden plank with cream writing: the points under a count.
class Plank extends StatelessWidget {
  const Plank(this.text, {super.key, this.size = 12});
  final String text;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(horizontal: size * 0.75, vertical: size * 0.12),
    decoration: woodDecoration(),
    child: WoodText(text, size: size),
  );
}

/// An award as a cream coin with its symbol (assets/coins, from tools/make_coins.py).
class Coin extends StatelessWidget {
  const Coin(this.kind, {super.key, this.size = 16});
  final GameKind kind;
  final double size;
  @override
  Widget build(BuildContext context) => Tooltip(
    message: kind.label,
    child: Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.17),
      decoration: BoxDecoration(
        color: kCream,
        shape: BoxShape.circle,
        border: Border.all(color: kBrown, width: math.max(1.5, size / 11)),
        boxShadow: [BoxShadow(color: kBrown, offset: Offset(0, math.max(1, size / 15)))],
      ),
      child: Image.asset('assets/coins/${kind.index}.png', filterQuality: FilterQuality.medium),
    ),
  );
}

/// Coins in a wrapping row. Past [max], only the latest show, with "+N" for the rest.
class CoinRow extends StatelessWidget {
  const CoinRow(this.kinds, {super.key, this.size = 16, this.max = 16, this.alignment = WrapAlignment.center});
  final List<GameKind> kinds;
  final double size;
  final int max;
  final WrapAlignment alignment;
  @override
  Widget build(BuildContext context) {
    final hidden = kinds.length > max ? kinds.length - max : 0;
    return Wrap(
      spacing: 3,
      runSpacing: 3,
      alignment: alignment,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final k in kinds.skip(hidden)) Coin(k, size: size),
        if (hidden > 0) WoodText('+$hidden', size: size * 0.75),
      ],
    );
  }
}

/// The part of the day at [time] there, as the logger works it out.
DayPart dayPartAt(DateTime time, double lat, double lon) => gameDayPart(time.millisecondsSinceEpoch ~/ 1000, lat, lon);

/// The logger's lake picture for [part]: the water above the jetty, filling the space.
class LakePicture extends StatelessWidget {
  const LakePicture(this.part, {super.key});
  final DayPart part;
  @override
  Widget build(BuildContext context) {
    final (w, h, jetty) = lakePictureSizes[part.name]!;
    return LayoutBuilder(
      builder: (context, box) {
        final bw = box.maxWidth, bh = box.maxHeight;
        final scale = math.max(bw / w, bh / jetty);
        return ClipRect(
          child: Stack(
            children: [
              Positioned(
                left: (bw - w * scale) / 2,
                top: (bh - jetty * scale) / 2,
                width: w * scale,
                height: h * scale,
                child: Image.asset(
                  'assets/backgrounds/${part.name}.jpg',
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.low,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// One angler on a lake scoreboard: name tag, count, points plank and coins.
class AnglerScore extends StatelessWidget {
  const AnglerScore({
    super.key,
    required this.name,
    required this.fish,
    required this.points,
    required this.awards,
    this.digits = 56,
  });
  final String name;
  final int fish;
  final int points;
  final List<GameKind> awards;
  final double digits;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      NameTag(name),
      const SizedBox(height: 2),
      BigDigits('$fish', size: digits),
      const SizedBox(height: 2),
      Plank('$points pts'),
      if (awards.isNotEmpty) ...[const SizedBox(height: 8), CoinRow(awards, max: 14)],
    ],
  );
}

/// The lake for [part] behind [child], darkened a little at the top and bottom so
/// white writing reads on it.
class LakeBackdrop extends StatelessWidget {
  const LakeBackdrop({super.key, required this.part, required this.child});
  final DayPart part;
  final Widget child;
  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(child: LakePicture(part)),
      const Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x59000000), Color(0x00000000), Color(0x00000000), Color(0x59000000)],
              stops: [0, 0.35, 0.65, 1],
            ),
          ),
        ),
      ),
      child,
    ],
  );
}

/// A wooden strip along the bottom of a lake scoreboard.
class WoodStrip extends StatelessWidget {
  const WoodStrip({super.key, required this.child, this.height = 30});
  final Widget child;
  final double height;
  @override
  Widget build(BuildContext context) => Container(
    height: height,
    decoration: const BoxDecoration(
      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [kWood, kWoodDark]),
      border: Border(top: BorderSide(color: kWoodEdge, width: 2)),
    ),
    alignment: Alignment.center,
    child: child,
  );
}

/// White text with a soft shadow, for writing straight on the lake.
TextStyle onLake(TextStyle? s) => (s ?? const TextStyle()).copyWith(
  color: Colors.white,
  shadows: const [Shadow(color: Colors.black87, blurRadius: 3, offset: Offset(0, 1))],
);
