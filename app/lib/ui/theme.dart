import 'package:flutter/material.dart';

/// Deep harbour teal.
const Color seedColor = Color(0xFF0E6E78);

/// One colour per angler, used on pins, chips and counts everywhere: the
/// colour the logger shows them in, once a sync has said who is on the buttons.
const Map<String, Color> _anglerColors = {
  'Jase': Color(0xFFF97316), // orange
  'Matt': Color(0xFFD946EF), // fuchsia
};
const List<Color> _spareColors = [Color(0xFF22C55E), Color(0xFFEAB308), Color(0xFF3B82F6)];

/// The anglers the app shows: who is on the logger's buttons, in order.
abstract final class AnglerStyle {
  static List<String> shown = const ['Jase', 'Matt'];
  static Map<String, Color> _colours = {};

  /// [buttons] and [everyone] as (name, logger colour number).
  static void update(List<(String, int)> buttons, List<(String, int)> everyone) {
    Color c(int n) => Color(loggerColour(n));
    _colours = {for (final (name, n) in everyone) name: c(n), for (final (name, n) in buttons) name: c(n)};
    if (buttons.isNotEmpty) shown = [for (final (name, _) in buttons) name];
  }

  /// The logger's catch buttons, in order, as (name, colour): the membrane
  /// switch's yellow and green. The logger's screen shows each button's angler
  /// in that colour (ANGLER_BUTTON_COLOURS in the firmware's config.h).
  static const List<(String, int)> loggerButtons = [('yellow', 0xFFFFD600), ('green', 0xFF00C853)];

  static int loggerColour(int n) => const [
        0xFF2196F3, 0xFFFF5722, 0xFF4CAF50, 0xFF9C27B0, 0xFF009688, 0xFFE91E63, //
      ][n.clamp(0, 5)];
}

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

ThemeData buildTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(seedColor: seedColor, brightness: brightness);
  final base = ThemeData(colorScheme: scheme, useMaterial3: true, brightness: brightness);
  return base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      margin: EdgeInsets.zero,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: scheme.surfaceTint,
      centerTitle: false,
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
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
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
    }),
    sliderTheme: base.sliderTheme.copyWith(
      trackHeight: 4,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
    ),
  );
}
