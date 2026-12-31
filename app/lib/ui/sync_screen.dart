import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ble/protocol.dart';
import '../main.dart';
import '../sync/permissions.dart';
import '../sync/sync_controller.dart';
import 'format.dart';
import 'logger_strip.dart';

class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key, this.bringBack = false, this.show = false});

  /// Brings back a day that Start fresh put away, instead of syncing.
  final bool bringBack;

  /// Shows the last sync, if there was one, rather than starting another.
  final bool show;

  /// Pops with a trip id when the person taps "View trip".
  static Route<int> route({bool bringBack = false, bool show = false}) => PageRouteBuilder<int>(
        transitionDuration: const Duration(milliseconds: 420),
        reverseTransitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (_, _, _) => SyncScreen(bringBack: bringBack, show: show),
        transitionsBuilder: (_, a, _, child) {
          final curved = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
          return SlideTransition(
            position: Tween(begin: const Offset(0, 0.08), end: Offset.zero).animate(curved),
            child: FadeTransition(opacity: curved, child: child),
          );
        },
      );

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  late SyncController _sync;
  bool _started = false;
  SyncPhase? _lastPhase;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync = AppScope.of(context).sync;
    if (!_started) {
      _started = true;
      _sync.addListener(_onChange);
      _begin();
    }
  }

  bool _begun = false;

  /// Starts what this screen is for. A sync that began by itself is shown as
  /// it is; bringing a day back waits for it to finish.
  void _begin() {
    if (_begun || (_sync.busy && widget.bringBack)) return;
    _begun = true;
    if (_sync.busy || (widget.show && _sync.phase != SyncPhase.idle)) return;
    _sync.start(bringBack: widget.bringBack);
  }

  void _onChange() {
    if (!_begun && !_sync.busy) scheduleMicrotask(() => mounted ? _begin() : null);
    if (_sync.phase != _lastPhase) {
      if (_sync.phase == SyncPhase.done && _sync.summary.anythingNew && _sync.summary.unreadFiles == 0) HapticFeedback.mediumImpact();
      _lastPhase = _sync.phase;
    }
  }

  @override
  void dispose() {
    _sync.removeListener(_onChange);
    // A sync goes on without its screen; a search or a question doesn't.
    if (_sync.busy && (_sync.phase == SyncPhase.scanning || _sync.phase == SyncPhase.choosing)) _sync.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _sync,
      builder: (context, _) => Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: const Icon(Icons.close_rounded),
              tooltip: 'Close',
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            title: Text(widget.bringBack ? 'Bring back trips' : 'Sync logger'),
          ),
          body: SafeArea(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 350),
              switchInCurve: Curves.easeOutCubic,
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(a), child: child),
              ),
              child: KeyedSubtree(key: ValueKey(_phaseKey()), child: _body(context)),
            ),
          ),
      ),
    );
  }

  /// Groups phases that share a layout, so the visual doesn't flash between them.
  String _phaseKey() => switch (_sync.phase) {
        SyncPhase.idle || SyncPhase.scanning || SyncPhase.connecting || SyncPhase.checking => 'search',
        final p => p.name,
      };

  Widget _body(BuildContext context) {
    final s = _sync;
    switch (s.phase) {
      case SyncPhase.idle:
      case SyncPhase.scanning:
      case SyncPhase.connecting:
      case SyncPhase.checking:
        final (title, body) = switch (s.phase) {
          SyncPhase.connecting => ('Connecting…', 'Found ${s.deviceName ?? 'the logger'}.'),
          SyncPhase.checking when s.bringBack => ('Looking on the card…', 'Connected to ${s.deviceName ?? 'the logger'}.'),
          SyncPhase.checking => ('Checking for new data…', 'Connected to ${s.deviceName ?? 'the logger'}.'),
          _ => (
              'Looking for your logger…',
              '${s.link.records == false ? '$findOld ' : ''}Keep the phone within a few metres of it.'
            ),
        };
        return _Centered(
          visual: const _Radar(),
          title: title,
          body: body,
        );

      case SyncPhase.choosing:
        return _Archives(sync: s);

      case SyncPhase.needsPermission:
        return _Centered(
          visual: const _IconBubble(Icons.bluetooth_rounded),
          title: 'Allow Nearby devices',
          body: 'The Big League uses Bluetooth to download trips from your logger. '
              'Android calls this "Nearby devices". It doesn\'t use your location.',
          actions: [FilledButton(onPressed: s.requestPermission, child: const Text('Allow'))],
        );

      case SyncPhase.permissionBlocked:
        return _Centered(
          visual: const _IconBubble(Icons.bluetooth_disabled_rounded, error: true),
          title: 'Bluetooth permission is off',
          body: 'Open Settings, tap Permissions, and allow Nearby devices for The Big League. Then come back here.',
          actions: [
            FilledButton(onPressed: BlePermissions.openSettings, child: const Text('Open Settings')),
            OutlinedButton(onPressed: s.start, child: const Text('I\'ve allowed it')),
          ],
        );

      case SyncPhase.bluetoothOff:
        return _Centered(
          visual: const _IconBubble(Icons.bluetooth_disabled_rounded),
          title: 'Bluetooth is off',
          body: 'Turn on Bluetooth to reach the logger. Syncing starts as soon as it\'s on.',
          actions: [FilledButton(onPressed: s.enableBluetooth, child: const Text('Turn on Bluetooth'))],
        );

      case SyncPhase.bluetoothUnsupported:
        return const _Centered(
          visual: _IconBubble(Icons.bluetooth_disabled_rounded, error: true),
          title: 'No Bluetooth LE',
          body: 'This phone can\'t talk to the logger.',
        );

      case SyncPhase.notFound:
        return _Centered(
          visual: const _IconBubble(Icons.search_off_rounded),
          title: 'Logger not found',
          body: '',
          bodyWidget: _Tips([
            if (s.link.records == false) findOld else 'Check that the logger is switched on.',
            'Keep the phone within a few metres of it.',
            'Only one phone can connect at a time. Close The Big League on any other phone nearby.',
            if (s.link.records == null) 'If the logger hasn\'t been updated for a while: $findOld',
          ]),
          actions: [FilledButton(onPressed: s.start, child: const Text('Try again'))],
        );

      case SyncPhase.transferring:
        return _Transferring(sync: s);

      case SyncPhase.done:
        return _Done(sync: s);

      case SyncPhase.failed:
        return _Centered(
          visual: const _IconBubble(Icons.sync_problem_rounded, error: true),
          title: s.summary.anythingNew ? 'Sync interrupted' : 'Sync failed',
          body: s.error ?? 'Something went wrong.',
          actions: [
            FilledButton(onPressed: s.start, child: const Text('Try again')),
          ],
        );
    }
  }
}

class _Centered extends StatelessWidget {
  const _Centered({required this.visual, required this.title, required this.body, this.bodyWidget, this.actions = const []});
  final Widget visual;
  final String title;
  final String body;
  final Widget? bodyWidget;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, c) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 8, 28, 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: c.maxHeight - 32),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            SizedBox(height: 200, child: Center(child: visual)),
            const SizedBox(height: 24),
            Text(title, style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700), textAlign: TextAlign.center),
            if (body.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(body,
                  textAlign: TextAlign.center,
                  style: t.bodyLarge?.copyWith(color: cs.onSurfaceVariant, height: 1.4)),
            ],
            if (bodyWidget != null) ...[const SizedBox(height: 16), bodyWidget!],
            if (actions.isNotEmpty) const SizedBox(height: 32),
            for (final a in actions) Padding(padding: const EdgeInsets.only(bottom: 10), child: SizedBox(width: double.infinity, child: a)),
          ]),
        ),
      ),
    );
  }
}

class _IconBubble extends StatelessWidget {
  const _IconBubble(this.icon, {this.error = false});
  final IconData icon;
  final bool error;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.6, end: 1),
      duration: const Duration(milliseconds: 500),
      curve: Curves.elasticOut,
      builder: (_, v, child) => Transform.scale(scale: v, child: child),
      child: Container(
        width: 128,
        height: 128,
        decoration: BoxDecoration(
            color: error ? cs.errorContainer : cs.secondaryContainer, shape: BoxShape.circle),
        child: Icon(icon, size: 60, color: error ? cs.onErrorContainer : cs.onSecondaryContainer),
      ),
    );
  }
}

/// Pulsing rings around a Bluetooth icon while scanning.
class _Radar extends StatefulWidget {
  const _Radar();
  @override
  State<_Radar> createState() => _RadarState();
}

class _RadarState extends State<_Radar> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400))
    ..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) => CustomPaint(
        size: const Size(200, 200),
        painter: _RadarPainter(_c.value, cs.primary),
        child: SizedBox(
          width: 200,
          height: 200,
          child: Center(
            child: Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle, boxShadow: [
                BoxShadow(color: cs.primary.withValues(alpha: 0.35), blurRadius: 24, spreadRadius: 2),
              ]),
              child: Icon(Icons.bluetooth_searching_rounded, color: cs.onPrimary, size: 40),
            ),
          ),
        ),
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  _RadarPainter(this.t, this.color);
  final double t;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    for (var i = 0; i < 3; i++) {
      final p = (t + i / 3) % 1.0;
      final r = 42 + p * 58;
      canvas.drawCircle(
          c,
          r,
          Paint()
            ..color = color.withValues(alpha: (1 - p) * 0.35)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5);
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) => old.t != t;
}

class _Tips extends StatelessWidget {
  const _Tips(this.tips);
  final List<String> tips;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(16)),
      child: Column(children: [
        for (final (i, tip) in tips.indexed)
          Padding(
            padding: EdgeInsets.only(bottom: i == tips.length - 1 ? 0 : 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(
                radius: 11,
                backgroundColor: cs.primaryContainer,
                child: Text('${i + 1}', style: t.labelSmall?.copyWith(color: cs.onPrimaryContainer)),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(tip, style: t.bodyMedium?.copyWith(height: 1.35))),
            ]),
          ),
      ]),
    );
  }
}

/// What Start fresh has put away on the logger: pick one, then the day.
class _Archives extends StatelessWidget {
  const _Archives({required this.sync});
  final SyncController sync;

  static DateTime _day(int d) => DateTime(d ~/ 10000, d ~/ 100 % 100, d % 100);

  Future<void> _pick(BuildContext context, ArchiveEvent a) async {
    final first = _day(a.firstDay), last = _day(a.lastDay);
    final day = await showDatePicker(
      context: context,
      helpText: 'Day to bring back',
      initialDate: last,
      // The logger's days are UTC, so a day here can start or end in the next one.
      firstDate: DateTime(first.year, first.month, first.day - 1),
      lastDate: DateTime(last.year, last.month, last.day + 1),
    );
    if (day != null) sync.choose(a, day);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    if (sync.archives.isEmpty) {
      return _Centered(
        visual: const _IconBubble(Icons.inventory_2_outlined),
        title: 'Nothing put away',
        body: 'There are no tracks in an archive on this logger\'s card.',
        actions: [FilledButton(onPressed: () => Navigator.of(context).maybePop(), child: const Text('Done'))],
      );
    }
    return ListView(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: Text(
            'Start fresh put these away on the logger\'s card. Pick one, then the day to bring back to this phone. '
            'The archive stays as it is.',
            style: t.bodyLarge),
      ),
      for (final a in sync.archives)
        ListTile(
          leading: const Icon(Icons.inventory_2_outlined),
          title: Text(switch (a.madeAt) {
            final at? => 'Put away ${Fmt.dayShort(at)}, ${Fmt.time(at)}',
            null => 'Put away before the GPS had the time',
          }),
          subtitle: Text('Track from ${Fmt.dayShort(_day(a.firstDay))} to ${Fmt.dayShort(_day(a.lastDay))} · '
              '${Fmt.bytes(a.bytes)}'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _pick(context, a),
        ),
    ]);
  }
}

class _Transferring extends StatelessWidget {
  const _Transferring({required this.sync});
  final SyncController sync;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final total = sync.totalBytes, got = sync.receivedBytes;
    final frac = total == 0 ? 0.0 : got / total;
    final speed = sync.speed;
    final eta = speed != null && speed > 0 ? Duration(seconds: ((total - got) / speed).round()) : null;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(28, 8, 28, 24),
      child: Column(children: [
        const SizedBox(height: 12),
        SizedBox(
          width: 200,
          height: 200,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: frac),
            duration: const Duration(milliseconds: 250),
            builder: (_, v, _) => CustomPaint(
              painter: _RingPainter(v, cs.primary, cs.surfaceContainerHighest),
              // Inside the ring the label shrinks to fit rather than overflow.
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('${(v * 100).floor()}%',
                        style: t.displaySmall?.copyWith(
                            fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()])),
                    Text(Fmt.bytes(got), style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 24),
        Text(sync.bringBack ? 'Bringing it back' : 'Syncing', style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
        if (sync.current != null) ...[
          const SizedBox(height: 4),
          Text(sync.current!, textAlign: TextAlign.center, style: t.bodyMedium),
        ],
        const SizedBox(height: 8),
        Text(
          [
            if (speed != null) '${Fmt.bytes(speed.round())}/s',
            if (eta != null) '${eta.inMinutes > 0 ? '${eta.inMinutes} min ' : ''}${eta.inSeconds % 60} s left',
          ].join(' · ').ifEmpty('Starting…'),
          style: t.bodyLarge?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 24),
        Text('Keep the phone near the logger. Each piece is checked and saved here before the logger counts it '
            'as synced. Nothing is deleted from the logger.',
            textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
      ]),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.v, this.color, this.track);
  final double v;
  final Color color, track;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = rect.deflate(10);
    canvas.drawArc(r, 0, math.pi * 2, false,
        Paint()
          ..color = track
          ..style = PaintingStyle.stroke
          ..strokeWidth = 14);
    canvas.drawArc(r, -math.pi / 2, math.pi * 2 * v, false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 14);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.v != v || old.color != color;
}

/// Older firmware records nothing while a phone is connected, so the end of a sync says so.
const _putBack = 'The logger isn\'t recording yet. $backToRecording';

class _Done extends StatelessWidget {
  const _Done({required this.sync});
  final SyncController sync;

  @override
  Widget build(BuildContext context) {
    final s = sync.summary;
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final unread = s.unreadFiles;
    final notes = <String>[
      if (unread > 0)
        'The logger couldn\'t read $unread ${unread == 1 ? 'file' : 'files'} on its SD card, so something may be '
            'missing here. Turn the logger off and on, then sync again. If it keeps happening, check the card.',
      ?s.freshProblem,
      if (s.anythingNew && s.newPoints == 0 && !sync.bringBack) 'No new GPS points came with this sync.',
      if (s.newPoints > 0 && s.tripIds.isEmpty)
        s.newPoints == 1
            ? 'The new GPS point was logged at home, so there\'s no new trip to show.'
            : 'The ${s.newPoints} new GPS points were all logged at home, so there\'s no new trip to show.',
      if (sync.anglers == AnglersOutcome.sent) 'The logger has your new anglers.',
      if (sync.anglers == AnglersOutcome.failed)
        'The anglers didn\'t reach the logger (${sync.anglersError}). They\'re kept for the next sync.',
      if (s.undatedCatches > 0)
        '${s.undatedCatches} ${s.undatedCatches == 1 ? 'catch was' : 'catches were'} logged before the GPS had the time.',
      if (s.undoneCatches > 0) '${s.undoneCatches} ${s.undoneCatches == 1 ? 'catch was' : 'catches were'} undone on the logger.',
      if (s.badRows > 0) '${s.badRows} damaged ${s.badRows == 1 ? 'row was' : 'rows were'} skipped (cut off by a power switch-off).',
      if (s.anythingNew && sync.link.records == false) _putBack,
      if (sync.firmwareUpdateAvailable) 'There\'s an update for the logger. Keep the phone near it.',
    ];
    final firmwareButton = sync.firmwareUpdateAvailable
        ? OutlinedButton(
            onPressed: () {
              // The home screen shows how it's going.
              unawaited(AppScope.of(context).firmware.updateToBundled());
              Navigator.of(context).pop();
            },
            child: const Text('Update the logger'))
        : null;
    final noteWidget = notes.isEmpty
        ? null
        : Column(children: [
            for (final n in notes)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(n, textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              ),
          ]);
    final visual = unread > 0
        ? const _IconBubble(Icons.sync_problem_rounded, error: true)
        : const _IconBubble(Icons.check_rounded);
    if (sync.bringBack && s.newPoints == 0 && s.newCatches == 0 && unread == 0) {
      return _Centered(
        visual: const _IconBubble(Icons.search_off_rounded),
        title: 'Nothing new from that day',
        body: 'The archive has no track for it that isn\'t already on this phone. Try another day.',
        actions: [
          FilledButton(onPressed: sync.start, child: const Text('Pick another day')),
          OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
        ],
      );
    }
    if (!s.anythingNew) {
      return _Centered(
        visual: visual,
        title: unread > 0 ? 'Some files couldn\'t be read' : 'All caught up',
        body: unread > 0 ? '' : 'This phone already has everything the logger has logged. $_putBack',
        bodyWidget: noteWidget,
        actions: [
          FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
          ?firmwareButton,
        ],
      );
    }
    final trips = s.tripIds.toList()..sort();
    final days = s.trackDays.where((d) => d != 0).length;
    return _Centered(
      visual: visual,
      title: sync.bringBack && unread == 0
          ? 'Brought back'
          : unread > 0
              ? 'Synced, with files missing'
              : 'Synced',
      body: [
        Fmt.bytes(s.bytes),
        if (days > 0) '$days ${days == 1 ? 'day' : 'days'} of track',
        if (trips.isNotEmpty) '${trips.length} ${trips.length == 1 ? 'trip' : 'trips'}',
        '${s.newCatches} new ${s.newCatches == 1 ? 'catch' : 'catches'}',
      ].join(' · '),
      bodyWidget: noteWidget,
      actions: [
        if (trips.isNotEmpty)
          FilledButton(
            onPressed: () => Navigator.of(context).pop(trips.last),
            child: Text(trips.length == 1 ? 'View trip' : 'View latest trip'),
          ),
        OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
        ?firmwareButton,
      ],
    );
  }
}
