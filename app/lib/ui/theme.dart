import 'package:flutter/material.dart';

/// Deep harbour teal.
const Color seedColor = Color(0xFF0E6E78);

/// One colour per angler, used on pins, chips and counts everywhere: the
/// colour the logger shows them in, once a sync has said who is on the buttons.
/// Kept clear of red, yellow and green, which mean the logger's status.
const Map<String, Color> _anglerColors = {
  'Jase': Color(0xFF7440B4), // purple
  'Matt': Color(0xFF2FA0D8), // light blue
};
const List<Color> _spareColors = [Color(0xFFE91E63), Color(0xFF009688), Color(0xFF8D6E63)];

/// The anglers the app shows: who is on the logger's buttons, in order.
abstract final class AnglerStyle {
  static List<String> shown = const ['Jase', 'Matt'];
  static Map<String, Color> _colours = {};

  /// [buttons] and [everyone] as (name, logger colour number). Whoever is on a
  /// catch button gets that button's player colour, as on the logger's screen; the
  /// number is for everyone else.
  static void update(List<(String, int)> buttons, List<(String, int)> everyone) {
    Color c(int n) => Color(loggerColour(n));
    _colours = {
      for (final (name, n) in everyone) name: c(n),
      for (final (i, (name, n)) in buttons.indexed) name: i < loggerButtons.length ? Color(loggerButtons[i]) : c(n),
    };
    if (buttons.isNotEmpty) shown = [for (final (name, _) in buttons) name];
  }

  /// The player colour of each of the logger's catch buttons, in order: purple
  /// and light blue. The logger's screen shows each button's angler in that
  /// colour (ANGLER_BUTTON_COLOURS in the firmware's config.h).
  static const List<int> loggerButtons = [0xFF7440B4, 0xFF2FA0D8];

  static int loggerColour(int n) => const [
    0xFF2196F3, 0xFFFF5722, 0xFF4CAF50, 0xFF9C27B0, 0xFF009688, 0xFFE91E63, //
  ][n.clamp(0, 5)];
}

/// The anglers of a trip with these catches, for scoring it: the shown anglers
/// (button order), then anyone else on it.
List<String> tripAnglers(Map<String, int> catchesByAngler) => withShownAnglers(catchesByAngler).keys.toList();

/// [m] with every shown angler in it, at 0 if they have none.
Map<String, int> withShownAnglers(Map<String, int> m) => {for (final a in AnglerStyle.shown) a: 0, ...m};

Color anglerColor(String angler) {
  final c = AnglerStyle._colours[angler] ?? _anglerColors[angler];
  if (c != null) return c;
  return _spareColors[angler.hashCode.abs() % _spareColors.length];
}

String colorHex(Color c) {
  final v = c.toARGB32() & 0xFFFFFF;
  return '#${v.toRadixString(16).padLeft(6, '0')}';
}

/// Route speed shading, slow to fast (km/h stops). Kept clear of the angler colours.
const List<(double, Color)> speedRamp = [
  (0, Color(0xFF6366F1)), // indigo: drifting
  (5, Color(0xFF0EA5E9)), // sky: trolling
  (14, Color(0xFF22D3EE)), // cyan
  (24, Color(0xFFA3E635)), // lime: running
  (35, Color(0xFFFDE047)), // yellow: flat out
];

// The light theme's cosy cabin colours (docs/art-direction.md; lib/ui/cabin.dart
// has the rest): a warm page, white cards with a warm edge, and a cream Sync
// button with a brown edge. The dark theme isn't designed yet and keeps the
// original look.
const _warmPage = Color(0xFFFBF7EF);
const _warmEdge = Color(0xFFEADFCB);
const _cream = Color(0xFFFBECCB);
const _brown = Color(0xFF4A2C17);

ThemeData buildTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(seedColor: seedColor, brightness: brightness);
  final base = ThemeData(colorScheme: scheme, useMaterial3: true, brightness: brightness);
  final light = brightness == Brightness.light;
  return base.copyWith(
    scaffoldBackgroundColor: light ? _warmPage : scheme.surface,
    cardTheme: CardThemeData(
      elevation: 0,
      color: light ? Colors.white : scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: light ? const BorderSide(color: _warmEdge) : BorderSide.none,
      ),
      margin: EdgeInsets.zero,
    ),
    appBarTheme: AppBarTheme(backgroundColor: scheme.surface, surfaceTintColor: scheme.surfaceTint, centerTitle: false),
    floatingActionButtonTheme: light
        ? FloatingActionButtonThemeData(
            backgroundColor: _cream,
            foregroundColor: _brown,
            elevation: 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: _brown, width: 2),
            ),
            extendedTextStyle: const TextStyle(
              fontFamily: 'Fredoka',
              fontSize: 16,
              fontWeight: FontWeight.w700,
              fontVariations: [FontVariation('wght', 700)],
            ),
          )
        : FloatingActionButtonThemeData(
            backgroundColor: scheme.primaryContainer,
            foregroundColor: scheme.onPrimaryContainer,
            extendedTextStyle: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 52),
        textStyle: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.android: PredictiveBackPageTransitionsBuilder()},
    ),
    sliderTheme: base.sliderTheme.copyWith(
      trackHeight: 4,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
    ),
  );
}
