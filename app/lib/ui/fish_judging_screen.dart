import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:photo_manager/photo_manager.dart';

import '../core/fish_judging.dart';
import '../core/place_time.dart';
import '../data/repository.dart';
import '../data/tv_review.dart';
import '../main.dart';
import 'cabin.dart';
import 'format.dart';
import 'theme.dart';
import 'trip_extras.dart';

/// One photo of a catch, read when it's shown, about [px] across.
typedef FishShot = Future<Uint8List?> Function(int px);

/// A session's photos by catch id, and whether the app may see photos.
typedef FishShots = Future<(PhotoAccess, Map<int, List<FishShot>>)> Function(TripData d, List<Trip> all);

Future<(PhotoAccess, Map<int, List<FishShot>>)> _galleryShots(TripData d, List<Trip> all) async {
  final p = await PhotoService.forTrip(d, all);
  return (
    p.access,
    {
      for (final e in p.byCatch.entries)
        e.key: [for (final a in e.value) (int px) => a.thumbnailDataWithSize(ThumbnailSize(px, px), quality: 88)],
    },
  );
}

/// A day of the trip: its sessions.
class _Day {
  _Day(this.sessions);
  final List<TripData> sessions;
  int get fromMs => sessions.first.trip.stats.startMs;
  DateTime get at => sessions.first.trip.stats.start;
}

/// A fish on the table: a catch with its photos, or one added without any.
class _Fish {
  _Fish(this.key, this.who, {this.caughtMs, this.time, this.shots = const []});
  final String key;
  String who;
  final int? caughtMs;
  final String? time;
  final List<FishShot> shots;
}

enum _Step { lineUp, duel, score }

/// Judging the biggest fish, at home with both of them looking (docs/app.md).
/// They tap the day's fish photos biggest first, the day's biggest meets the
/// biggest of the trip's other days, and then it says who's winning. Nothing is
/// measured and nobody picks photos: every photo near a catch is there, and one
/// that shows no fish just isn't tapped.
class FishJudgingScreen extends StatefulWidget {
  const FishJudgingScreen({super.key, required this.tripId, this.shots = _galleryShots, this.now});
  final int tripId;
  final FishShots shots;
  final DateTime? now;

  static Route<void> route(int tripId) => MaterialPageRoute(builder: (_) => FishJudgingScreen(tripId: tripId));

  @override
  State<FishJudgingScreen> createState() => _FishJudgingScreenState();
}

class _FishJudgingScreenState extends State<FishJudgingScreen> {
  late Repository _repo;
  bool _started = false, _loaded = false, _saving = false;

  /// Fishing from home goes by the day; anywhere else it's a trip.
  bool _atHome = false;
  String? _error;
  PhotoAccess _access = PhotoAccess.granted;

  List<_Day> _days = const [];
  List<String> _names = const [];
  Map<String, int> _count = const {};
  final _shots = <int, List<FishShot>>{}; // by the catch's time
  Judging _judging = const Judging();

  _Step _step = _Step.score;
  late _Day _day;
  List<_Fish> _table = const [];
  List<String> _order = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _repo = AppScope.of(context).repo;
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final all = await _repo.trips();
      final open = await _repo.trip(widget.tripId);
      if (open == null) throw StateError('That session is gone.');
      final home = await _repo.home();
      _atHome = fromHome(open, home);
      final sessions = [for (final t in tripGroup(all, open, home)) ?await _repo.tripData(t.id)];
      final days = <int, List<TripData>>{};
      final count = <String, int>{};
      for (final d in sessions) {
        (days[dayOf(d.trip.stats.start)] ??= []).add(d);
        d.trip.stats.catchesByAngler.forEach((n, c) => count[n] = (count[n] ?? 0) + c);
      }
      _days = [for (final s in days.values) _Day(s)];
      _day = _days.firstWhere((d) => d.sessions.any((s) => s.trip.id == widget.tripId));
      _count = count;
      _names = tripAnglers(count);
      _judging = await _repo.judging();
      await _findShots(all);
      if (_judgedDay(_day) == null && _hasShots(_day)) {
        _lineUp(_day);
      } else {
        _next();
      }
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _loaded = true);
  }

  Future<void> _findShots(List<Trip> all) async {
    _shots.clear();
    for (final d in [for (final day in _days) ...day.sessions]) {
      try {
        final (access, byCatch) = await widget.shots(d, all);
        _access = access;
        for (final c in d.catches) {
          final s = byCatch[c.id];
          if (s != null && c.event.t != null) (_shots[c.event.t!] ??= []).addAll(s);
        }
      } catch (_) {
        // a fish can still be added without its photo
      }
    }
  }

  Future<void> _allowPhotos() async {
    if (_access == PhotoAccess.notAsked) {
      await PhotoService.request();
    } else {
      await PhotoService.openSettings();
    }
    await _findShots(await _repo.trips());
    if (mounted) setState(() => _lineUp(_day));
  }

  bool _hasShots(_Day d) => d.sessions.any((s) => s.catches.any((c) => _shots.containsKey(c.event.t)));

  JudgedDay? _judgedDay(_Day d) {
    for (final s in d.sessions) {
      final j = _judging.dayIn(s.trip.stats.startMs, s.trip.stats.endMs);
      if (j != null) return j;
    }
    return null;
  }

  List<JudgedDay> get _judged => [for (final d in _days) ?_judgedDay(d)];

  /// The days still to judge: ones with a photo near a catch, and the day they opened.
  List<_Day> get _toJudge => [
    for (final d in _days)
      if (_judgedDay(d) == null && (_hasShots(d) || d == _day)) d,
  ];

  // ---- Steps ----

  /// Puts [day]'s fish on the table, as they were judged if they have been.
  void _lineUp(_Day day) {
    _day = day;
    final was = {for (final f in _judgedDay(day)?.big ?? const <BigFish>[]) f.key: f};
    _table = [
      for (final s in day.sessions)
        for (final c in s.catches)
          if (c.event.t != null && _shots.containsKey(c.event.t))
            _Fish(
              '${c.event.t}-${c.angler}',
              was['${c.event.t}-${c.angler}']?.who ?? c.angler,
              caughtMs: c.event.t,
              time: Fmt.time(s.trip.stats.at(c.event.t!)),
              shots: _shots[c.event.t]!,
            ),
    ];
    // and any big one that has no photo, or whose photo has gone
    for (final f in was.values) {
      if (!_table.any((t) => t.key == f.key)) _table.add(_Fish(f.key, f.who, caughtMs: f.caughtMs));
    }
    _order = [...was.keys];
    _step = _Step.lineUp;
  }

  /// The decider if two days' biggest still have to meet, else the score.
  void _next() => _step = biggestOf(_judged, _judging.duels).length > 1 ? _Step.duel : _Step.score;

  Future<void> _save(Judging j) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _repo.setJudging(j);
      _judging = j;
      _next();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Couldn't save that. $e")));
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _done() => _save(
    _judging.withDay(
      JudgedDay(_day.fromMs, [
        for (final k in _order)
          () {
            final f = _table.firstWhere((f) => f.key == k);
            return BigFish(f.key, f.who, caughtMs: f.caughtMs);
          }(),
      ]),
      old: _judgedDay(_day),
    ),
  );

  void _tap(_Fish f) {
    HapticFeedback.selectionClick();
    setState(
      () => _order = _order.contains(f.key)
          ? [
              for (final k in _order)
                if (k != f.key) k,
            ]
          : [..._order, f.key],
    );
  }

  void _swap(_Fish f) => setState(() => f.who = _names[(_names.indexOf(f.who) + 1) % _names.length]);

  void _addOne() => setState(() {
    final f = _Fish('x${DateTime.now().microsecondsSinceEpoch}', _names.first);
    _table = [..._table, f];
    _order = [..._order, f.key]; // they've said it's big
  });

  // ---- Screens ----

  String _dayName(_Day d) => DateFormat('EEEE').format(wallClock(d.at));

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Biggest fish')),
    body: !_loaded
        ? const Center(child: CircularProgressIndicator())
        : _error != null
        ? Center(
            child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)),
          )
        : SafeArea(
            child: switch (_step) {
              _Step.lineUp => _lineUpView(),
              _Step.duel => _duelView(),
              _Step.score => _scoreView(),
            },
          ),
    bottomNavigationBar: _loaded && _error == null && _step == _Step.lineUp
        ? SafeArea(
            minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(
              onPressed: _saving ? null : _done,
              child: Text(
                _order.isEmpty
                    ? 'None were big'
                    : _order.length == _table.length
                    ? 'Done'
                    : "The rest aren't big",
              ),
            ),
          )
        : null,
  );

  Widget _heading(String title, String under) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: fredoka(28, color: cs.onSurface, height: 1.15)),
          const SizedBox(height: 4),
          Text(under, style: t.bodyLarge?.copyWith(color: cs.onSurfaceVariant)),
        ],
      ),
    );
  }

  Widget _page(List<Widget> children) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
  );

  Widget _lineUpView() {
    final noPhotos = !_table.any((f) => f.shots.isNotEmpty);
    return LayoutBuilder(
      builder: (_, box) {
        final w = (box.maxWidth - 32 - 12) / 2;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _heading(
                _order.isEmpty ? 'Tap the biggest fish' : 'Next biggest?',
                _order.isNotEmpty
                    ? "Keep going until the rest aren't big."
                    : noPhotos
                    ? 'No photo was taken near a catch on ${_dayName(_day)}.'
                    : '${_dayName(_day)}. A fish held close to the camera looks bigger than it is.',
              ),
              if (_access != PhotoAccess.granted) ...[
                OutlinedButton(onPressed: _allowPhotos, child: const Text('Let the app see your photos')),
                const SizedBox(height: 12),
              ],
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [for (final f in _table) SizedBox(width: w, child: _tableCard(f))],
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _names.isEmpty ? null : _addOne,
                icon: const Icon(Icons.add_rounded),
                label: const Text('A big one with no photo'),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _tableCard(_Fish f) {
    final cs = Theme.of(context).colorScheme;
    final place = _order.indexOf(f.key);
    return Card(
      clipBehavior: Clip.antiAlias,
      shape: place < 0
          ? null
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: const BorderSide(color: Color(0xFFE3A92B), width: 4),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 6 / 5,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Semantics(
                  button: true,
                  label: "${f.who}'s fish${f.time == null ? '' : ', ${f.time}'}",
                  child: InkWell(
                    key: ValueKey('fish ${f.key}'),
                    onTap: () => _tap(f),
                    child: _FishPicture(f.shots.firstOrNull),
                  ),
                ),
                if (place >= 0)
                  Positioned(
                    left: 8,
                    top: 8,
                    child: IgnorePointer(
                      child: Container(
                        width: 40,
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF6C64A),
                          shape: BoxShape.circle,
                          border: Border.all(color: kBrown, width: 3),
                        ),
                        child: Text('${place + 1}', style: fredoka(22, height: 1), textScaler: TextScaler.noScaling),
                      ),
                    ),
                  ),
                if (f.shots.isNotEmpty)
                  Positioned(
                    right: 0,
                    top: 0,
                    child: IconButton(
                      tooltip: 'Look closer',
                      onPressed: () => _lookCloser(f.shots),
                      icon: Icon(f.shots.length > 1 ? Icons.photo_library_rounded : Icons.zoom_in_rounded),
                      style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                    ),
                  ),
              ],
            ),
          ),
          InkWell(
            onTap: _names.length > 1 ? () => _swap(f) : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  NameTag(f.who, size: 14),
                  Text(f.time ?? 'no photo', style: TextStyle(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// All of a fish's photos, full screen, with pinch to zoom.
  void _lookCloser(List<FishShot> shots) => showDialog<void>(
    context: context,
    builder: (context) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        children: [
          PageView(
            children: [
              for (final s in shots)
                InteractiveViewer(
                  maxScale: 6,
                  child: Center(child: _FishPicture(s, px: 1600, fit: BoxFit.contain)),
                ),
            ],
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
                style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  List<FishShot> _shotsOf(BigFish f) => _shots[f.caughtMs] ?? const [];

  String _dayOf(BigFish f) {
    for (final d in _days) {
      if (_judgedDay(d)?.big.any((b) => b.key == f.key) ?? false) return _dayName(d);
    }
    return '';
  }

  Widget _duelView() {
    final left = biggestOf(_judged, _judging.duels);
    final a = left[0].first, b = left[1].first;
    Widget side(BigFish f, BigFish other) => Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('duel ${f.key}'),
        onTap: _saving ? null : () => _save(_judging.withDuel(Duel(f.key, other.key))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 16 / 10,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _FishPicture(_shotsOf(f).firstOrNull, px: 1000),
                  if (_shotsOf(f).isNotEmpty)
                    Align(
                      alignment: Alignment.topRight,
                      child: IconButton(
                        tooltip: 'Look closer',
                        onPressed: () => _lookCloser(_shotsOf(f)),
                        icon: const Icon(Icons.zoom_in_rounded),
                        style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  NameTag(f.who),
                  Text(_dayOf(f), style: Theme.of(context).textTheme.bodyLarge),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return _page([
      _heading('Which one was bigger?', 'Tap the bigger fish.'),
      side(a, b),
      const SizedBox(height: 12),
      side(b, a),
      const SizedBox(height: 8),
      TextButton(
        onPressed: _saving ? null : () => _save(_judging.withDuel(Duel(a.key, b.key, draw: true))),
        child: const Text("Can't split them"),
      ),
    ]);
  }

  Widget _scoreView() {
    final s = standings(_names, _count, _judged, _judging.duels);
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final what = _atHome ? 'the day' : 'the trip';
    final last = _days.last.sessions.last.trip.stats;
    final now = widget.now ?? DateTime.now();
    // A day is over at midnight there; a trip once no new session could join it.
    final over = _atHome
        ? dayOf(last.at(now.millisecondsSinceEpoch)) != dayOf(last.start)
        : now.millisecondsSinceEpoch - last.endMs > tripBreak.inMilliseconds;
    final l = s.leader;
    final title = l == null ? 'All square' : '${s.names[l]} ${over ? 'wins' : 'is winning'} $what';
    final under = l == null
        ? (over ? 'Nobody took more of the three.' : 'Nobody is ahead yet.')
        : '${over ? 'Took' : 'Ahead on'} ${s.won[l]} of 3: most fish, biggest fish, most big fish.';
    Widget row(String label, List<Widget> cells, {Widget? below}) => Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          children: [
            Text(label, style: t.titleMedium),
            const SizedBox(height: 6),
            Row(
              children: [for (final c in cells) Expanded(child: Center(child: c))],
            ),
            ?below,
          ],
        ),
      ),
    );
    Widget number(int n, bool top) => Container(
      constraints: const BoxConstraints(minWidth: 72),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      decoration: BoxDecoration(color: top ? const Color(0xFFF6C64A) : null, borderRadius: BorderRadius.circular(12)),
      child: Text(
        '$n',
        textAlign: TextAlign.center,
        style: fredoka(32, color: top ? kBrown : cs.onSurface, height: 1.2),
      ),
    );
    final has = {for (final f in s.biggest) f.who};
    final none = s.biggest.isEmpty;
    return _page([
      const Icon(Icons.emoji_events_rounded, size: 64, color: Color(0xFFE3A92B)),
      Text(
        title,
        textAlign: TextAlign.center,
        style: fredoka(28, color: cs.onSurface, height: 1.15),
      ),
      const SizedBox(height: 4),
      Text(
        under,
        textAlign: TextAlign.center,
        style: t.bodyLarge?.copyWith(color: cs.onSurfaceVariant),
      ),
      const SizedBox(height: 16),
      Row(
        children: [for (final n in s.names) Expanded(child: Center(child: NameTag(n)))],
      ),
      const SizedBox(height: 12),
      row('Most fish', [for (var i = 0; i < s.names.length; i++) number(s.fish[i], s.mostFish == i)]),
      const SizedBox(height: 10),
      row(
        'Biggest fish',
        [
          for (final n in s.names)
            has.contains(n)
                ? const Icon(Icons.emoji_events_rounded, size: 40, color: Color(0xFFE3A92B))
                : const SizedBox(height: 40),
        ],
        below: none
            ? Text('Not judged yet', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant))
            : Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final f in s.biggest.take(3))
                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: GestureDetector(
                            onTap: _shotsOf(f).isEmpty ? null : () => _lookCloser(_shotsOf(f)),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: SizedBox(width: 180, height: 120, child: _FishPicture(_shotsOf(f).firstOrNull)),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
      ),
      const SizedBox(height: 10),
      row('Big fish', [for (var i = 0; i < s.names.length; i++) number(s.big[i], s.mostBig == i)]),
      const SizedBox(height: 16),
      for (final d in _toJudge)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: FilledButton(onPressed: () => setState(() => _lineUp(d)), child: Text('Judge ${_dayName(d)}')),
        ),
      for (final d in _days)
        if (_judgedDay(d) != null)
          TextButton(onPressed: () => setState(() => _lineUp(d)), child: Text('Judge ${_dayName(d)} again')),
    ]);
  }
}

/// A fish's photo, or a plain fish if there's none or it can't be read.
class _FishPicture extends StatefulWidget {
  const _FishPicture(this.shot, {this.px = 600, this.fit = BoxFit.cover});
  final FishShot? shot;
  final int px;
  final BoxFit fit;
  @override
  State<_FishPicture> createState() => _FishPictureState();
}

class _FishPictureState extends State<_FishPicture> {
  late Future<Uint8List?>? _bytes = widget.shot?.call(widget.px);

  @override
  void didUpdateWidget(_FishPicture old) {
    super.didUpdateWidget(old);
    if (old.shot != widget.shot) _bytes = widget.shot?.call(widget.px);
  }

  @override
  Widget build(BuildContext context) {
    const blank = ColoredBox(
      color: kChip,
      child: Center(child: Icon(Icons.set_meal_rounded, size: 56, color: kDayLabel)),
    );
    if (_bytes == null) return blank;
    return FutureBuilder(
      future: _bytes,
      builder: (_, s) => s.data != null
          ? Image.memory(s.data!, fit: widget.fit, gaplessPlayback: true, errorBuilder: (_, _, _) => blank)
          : s.connectionState == ConnectionState.done
          ? blank
          : const ColoredBox(color: kChip),
    );
  }
}
