import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/battery_sets.dart';
import '../core/place_time.dart';
import '../main.dart';
import 'format.dart';

/// Settings > Batteries: each set of batteries the logger has run on, the
/// current one first (lib/core/battery_sets.dart).
class BatteriesScreen extends StatefulWidget {
  const BatteriesScreen({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const BatteriesScreen());

  @override
  State<BatteriesScreen> createState() => _BatteriesScreenState();
}

class _BatteriesScreenState extends State<BatteriesScreen> {
  Future<List<BatterySet>>? _sets;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sets ??= AppScope.of(context).repo.batteries();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Batteries')),
      body: FutureBuilder<List<BatterySet>>(
        future: _sets,
        builder: (context, snap) {
          if (snap.hasError) return const _Message('The battery readings couldn\'t be read.');
          final sets = snap.data?.reversed.toList();
          if (sets == null) return const Center(child: CircularProgressIndicator());
          if (sets.isEmpty) return const _Message('No battery readings yet. They come with the next sync.');
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              BatterySetCard(sets.first, current: true),
              if (sets.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
                  child: Text('Before that', style: t.titleLarge),
                ),
              for (final s in sets.skip(1))
                Padding(padding: const EdgeInsets.only(bottom: 12), child: BatterySetCard(s)),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
                child: Text(
                  'Recharging starts a new set too: the logger can\'t tell it from different batteries. '
                  'The charge is worked out from the voltage, so treat it as a guide.',
                  style: t.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(padding: const EdgeInsets.all(32), child: Text(text, textAlign: TextAlign.center)),
  );
}

/// One set: when it went in, the time switched on, and the charge as it fell.
class BatterySetCard extends StatelessWidget {
  const BatterySetCard(this.set, {super.key, this.current = false, this.now});
  final BatterySet set;
  final bool current;
  final DateTime? now;

  /// "12 days ago", by calendar day.
  static String daysAgo(DateTime t, DateTime now) {
    final a = wallClock(t), b = wallClock(now);
    final days = DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
    return days <= 0 ? 'today' : (days == 1 ? 'yesterday' : '$days days ago');
  }

  String get _title {
    final first = set.first, last = set.last;
    if (first == null || last == null) return 'Date not known';
    if (current) return '${set.firstIsLate ? 'In by' : 'Since'} ${Fmt.date(first)}';
    final from = Fmt.date(first), to = Fmt.date(last);
    return from == to ? from : '$from to $to';
  }

  String? get _subtitle {
    final first = set.first, last = set.last;
    if (!current || first == null || last == null) return null;
    return '${daysAgo(first, now ?? DateTime.now())}. '
        'Last synced reading ${Fmt.date(last)}, ${Fmt.time(last)}.';
  }

  static String _updatesText(BatterySet set) {
    final n = set.updates.length, cost = set.updateCost.percent;
    return '${n == 1 ? '1 firmware update, marked with a triangle' : '$n firmware updates, marked with triangles'}. '
        '${n == 1 ? 'It' : 'Together they'} took ${cost < 1 ? 'less than 1' : 'about ${cost.round()}'}% of the charge.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = theme.textTheme;
    final quiet = t.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final percent = set.percent, start = set.startPercent, left = set.hoursLeft, rate = set.percentPerHour;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_title, style: current ? t.titleLarge : t.titleMedium),
            if (_subtitle case final s?) Text(s, style: quiet),
            const SizedBox(height: 12),
            Wrap(
              spacing: 28,
              runSpacing: 12,
              children: [
                _Stat('Switched on', Fmt.duration(set.on)),
                if (percent != null)
                  _Stat(current ? 'Charge left' : 'Charge used',
                      current ? '${percent.round()}%' : '${start!.round()}% to ${percent.round()}%'),
                if (current && left != null) _Stat('Time left', 'about ${left.round()} h'),
              ],
            ),
            if (set.curve.length > 1) ...[
              const SizedBox(height: 16),
              ChargeChart(set.curve, updates: set.updates),
            ] else ...[
              const SizedBox(height: 8),
              Text('Not enough readings yet to show the charge.', style: quiet),
            ],
            if (set.updates.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(_updatesText(set), style: quiet),
            ],
            if (rate != null) ...[
              const SizedBox(height: 8),
              Text(
                '${set.updates.isEmpty ? 'Using' : 'Apart from updates, using'} ${rate.toStringAsFixed(1)}% an hour. A full charge would last about ${(100 / rate).round()} h '
                'switched on.',
                style: quiet,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value);
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        Text(value, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
      ],
    );
  }
}

/// Charge left against hours switched on. Touch or drag to read a point.
class ChargeChart extends StatefulWidget {
  const ChargeChart(this.curve, {super.key, this.updates = const []});
  final List<ChargePoint> curve;

  /// Hours on at each firmware update.
  final List<double> updates;

  @override
  State<ChargeChart> createState() => _ChargeChartState();
}

class _ChargeChartState extends State<ChargeChart> {
  ChargePoint? _picked;

  void _pick(double x, double left, double width) {
    final max = widget.curve.last.hours;
    final h = ((x - left) / (width - left)).clamp(0.0, 1.0) * max;
    setState(() => _picked = widget.curve.reduce((a, b) => (a.hours - h).abs() <= (b.hours - h).abs() ? a : b));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final label = theme.textTheme.bodySmall!.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final p = _picked;
    final left = _Painter.measure('100%', label, scaler).width + 8;
    final end = widget.curve.last;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          p == null
              ? 'Charge left by hours switched on'
              : '${p.hours.toStringAsFixed(1)} h on: ${p.percent.round()}%, ${(p.millivolts / 1000).toStringAsFixed(2)} V',
          style: label,
        ),
        const SizedBox(height: 8),
        Semantics(
          label: 'Charge fell from ${widget.curve.first.percent.round()}% to ${end.percent.round()}% '
              'over ${end.hours.toStringAsFixed(1)} hours switched on',
          child: LayoutBuilder(
            builder: (context, box) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _pick(d.localPosition.dx, left, box.maxWidth),
              onHorizontalDragUpdate: (d) => _pick(d.localPosition.dx, left, box.maxWidth),
              child: CustomPaint(
                size: Size(box.maxWidth, 128 + scaler.scale(20)),
                painter: _Painter(widget.curve, widget.updates, p, left, theme.colorScheme, label, scaler),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Painter extends CustomPainter {
  _Painter(this.curve, this.updates, this.picked, this.left, this.colors, this.label, this.scaler);
  final List<ChargePoint> curve;
  final List<double> updates;
  final ChargePoint? picked;
  final double left;
  final ColorScheme colors;
  final TextStyle label;
  final TextScaler scaler;

  static TextPainter measure(String s, TextStyle style, TextScaler scaler) =>
      TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr, textScaler: scaler)..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final bottomLabels = scaler.scale(20);
    final area = Rect.fromLTRB(left, 14, size.width - 5, size.height - bottomLabels);
    final hours = math.max(curve.last.hours, 0.1);
    Offset at(ChargePoint p) =>
        Offset(area.left + p.hours / hours * area.width, area.bottom - p.percent / 100 * area.height);

    final grid = Paint()
      ..color = colors.outlineVariant
      ..strokeWidth = 1;
    for (final pct in [0, 50, 100]) {
      final y = area.bottom - pct / 100 * area.height;
      canvas.drawLine(Offset(area.left, y), Offset(area.right, y), grid);
      final tp = measure('$pct%', label, scaler);
      tp.paint(canvas, Offset(left - 8 - tp.width, y - tp.height / 2));
    }
    final from = measure('0 h', label, scaler);
    from.paint(canvas, Offset(area.left, area.bottom + 4));
    final to = measure('${hours.toStringAsFixed(hours < 10 ? 1 : 0)} h', label, scaler);
    to.paint(canvas, Offset(area.right - to.width, area.bottom + 4));

    // A firmware update: a small triangle above the chart, and a line down to the curve's floor.
    for (final u in updates) {
      final x = area.left + (u / hours).clamp(0.0, 1.0) * area.width;
      canvas.drawLine(Offset(x, area.top), Offset(x, area.bottom), grid);
      canvas.drawPath(
        Path()..addPolygon([Offset(x - 5, 2), Offset(x + 5, 2), Offset(x, 10)], true),
        Paint()..color = colors.onSurfaceVariant,
      );
    }

    final path = Path()..moveTo(at(curve.first).dx, at(curve.first).dy);
    for (final p in curve.skip(1)) {
      path.lineTo(at(p).dx, at(p).dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = colors.primary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    final p = picked;
    if (p != null) canvas.drawLine(Offset(at(p).dx, area.top), Offset(at(p).dx, area.bottom), grid);
    canvas.drawCircle(at(p ?? curve.last), 4, Paint()..color = colors.primary);
  }

  @override
  bool shouldRepaint(_Painter old) =>
      old.curve != curve || old.picked != picked || old.colors != colors || old.scaler != scaler || old.left != left;
}
