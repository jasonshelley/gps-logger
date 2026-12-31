import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/astro.dart';
import '../core/gpx.dart';
import '../core/replay_link.dart';
import '../core/replay_share.dart';
import '../core/replay_turns.dart';
import '../core/ways.dart';
import '../core/session_conditions.dart';
import '../core/drifts.dart';
import '../data/repository.dart';
import '../data/trip_ways.dart';
import '../main.dart';
import 'catch_card.dart';
import 'fish_judging_screen.dart';
import 'format.dart';
import 'cabin.dart';
import 'score_card.dart';
import 'trip_scoreboard.dart';
import 'theme.dart';
import 'photos_ahead.dart';
import 'replay_track.dart';
import 'trip_extras.dart';
import 'trip_map.dart';
import 'trip_menu.dart';
import 'tv_review_screen.dart';
import 'widgets.dart';

class TripScreen extends StatefulWidget {
  const TripScreen({super.key, required this.tripId});
  final int tripId;

  static Route<void> route(int id) => MaterialPageRoute(builder: (_) => TripScreen(tripId: id));

  @override
  State<TripScreen> createState() => _TripScreenState();
}

class _TripScreenState extends State<TripScreen> with SingleTickerProviderStateMixin {
  TripData? _data;
  Object? _loadError;
  bool _loaded = false;
  bool _hasHome = false; // the trip started by leaving home
  final _mapKey = GlobalKey<TripMapState>();
  final _sheet = DraggableScrollableController();
  final _catchKeys = <int, GlobalKey>{};

  // Extras, loaded after the trip itself.
  TripPhotos? _photos;
  TripConditions? _conditions;
  bool _conditionsLoading = false;
  // The session's line under its times, for these conditions and ways.
  (TripConditions?, List<Way>, String?)? _line;
  String? _conditionsText(TripData d) {
    final c = _conditions;
    if (_line case (final was, final ways, final text) when identical(was, c) && identical(ways, _ways)) return text;
    // A drive or a walk with no fish isn't a session.
    final text = c?.weather == null || _ashore && d.catches.isEmpty
        ? null
        : conditionsLine(
            weather: c!.weather,
            startMs: d.trip.stats.startMs,
            endMs: d.trip.stats.endMs,
            track: d.track,
            drifts: findDrifts(d.track, [for (final k in d.catches) ?k.event.t], ways: _ways),
            ways: _ways,
            shore: knownShore(d));
    _line = (c, _ways, text);
    return text;
  }


  // Replay.
  late final Ticker _ticker = createTicker(_tick);
  Duration? _lastTick;
  // Only what shows the time follows it: building the whole screen again for
  // each step of the boat made the replay lag.
  final _replayTime = ValueNotifier<int?>(null); // null = not replaying
  int? get _replayT => _replayTime.value;
  set _replayT(int? t) => _replayTime.value = t;
  bool _playing = false;
  List<Way> _ways = const []; // car, on foot or boat
  /// Only driving and walking (Jason, 2026-12-30: "There will be trips where
  /// there is no boat").
  bool get _ashore => _ways.isNotEmpty && !_ways.any((w) => w.by == By.boat);
  int _speedIndex = 2;
  static const _speeds = [30, 60, 120, 300, 600, 1200];
  int _nextCatch = 0;
  StoredCatch? _moment;
  Timer? _momentTimer;
  late final AppLifecycleListener _life;
  // The trip's photos (Jason, 2026-12-28: "use all the photos during the time
  // of the track"): each shows for a few seconds as the replay reaches the time
  // it was taken, with the replay held.
  (AssetEntity, ImageProvider)? _photo;
  PhotosAhead? _ahead;
  ReplayTurns _turns = ReplayTurns(const []);
  int? _planSpeed; // what _turns was planned for
  List<Way>? _planWays;
  List<(int, AssetEntity)> _replayPhotos = const [];
  static List<(int, AssetEntity)> _photosDuring(TripData d, TripPhotos ph) {
    final s = d.trip.stats;
    final l = <(int, AssetEntity)>[
      for (final a in [...ph.byCatch.values.expand((x) => x), ...ph.unmatched])
        if (ph.atMs[a.id] case final at? when at >= s.startMs && at <= s.endMs) (at, a)
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return l;
  }

  static const _sheetInitial = 0.42;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: () {
      // back from the phone's Settings, perhaps with photo access
      if (_photos != null && _photos!.access != PhotoAccess.granted) unawaited(_loadPhotos());
    });
    _load();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _replayTime.dispose();
    _momentTimer?.cancel();
    _life.dispose();
    _sheet.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final services = AppScope.of(context);
      final d = await services.repo.tripData(widget.tripId);
      _hasHome = (await services.repo.home())?.set ?? false;
      if (d != null) {
        final ways = tripWays(d, services.httpClient);
        // With no signal, or a long drive the first time, the map doesn't wait.
        _ways = await ways.timeout(const Duration(milliseconds: 1500), onTimeout: () {
          unawaited(ways.then((w) {
            if (mounted) setState(() => _ways = w);
          }));
          return const [];
        });
      }
      if (!mounted) return;
      setState(() {
        _data = d;
        _loaded = true;
        if (d != null) _speedIndex = _defaultSpeed(d);
      });
      if (d != null) {
        unawaited(_loadPhotos());
        unawaited(_loadConditions());
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = e;
          _loaded = true;
        });
      }
    }
  }

  Future<void> _loadPhotos() async {
    final d = _data;
    if (d == null) return;
    try {
      final ph = await PhotoService.forTrip(d, await AppScope.of(context).repo.trips());
      if (mounted) {
        setState(() {
          _photos = ph;
          _replayPhotos = _photosDuring(d, ph);
          _photo = null;
          _plan(_speeds[_speedIndex]);
          _turns = ReplayTurns(_turns.stops)..seek(_replayT);
          _ahead = PhotosAhead(_replayPhotos.length, _readPhoto)..prepare(_turns.next);
        });
      }
    } catch (e) {
      final access = await PhotoService.current().catchError((_) => PhotoAccess.denied);
      if (mounted) setState(() => _photos = TripPhotos(access, const {}, const [], const {}, PhotoService.failed(e)));
    }
  }

  /// Works out where the replay stops for photos, again if the speed or the
  /// ways have changed, as those move the camera's stops.
  void _plan(int speed) {
    final d = _data!, map = _mapKey.currentState;
    if (map == null || _planSpeed == speed && identical(_planWays, _ways) && _turns.stops.length == _replayPhotos.length) return;
    _planSpeed = speed;
    _planWays = _ways;
    _turns = _turns.replan(ReplayTurns.plan([for (final p in _replayPhotos) p.$1], map.cutTimes(speed),
        (t) => replaySpeed(_ways, t, d.trip.stats.endMs, speed),
        end: d.trip.stats.endMs));
  }

  Future<ImageProvider?> _readPhoto(int i) async {
    final b = await _replayPhotos[i].$2.thumbnailDataWithSize(const ThumbnailSize(1080, 1080));
    if (b == null || !mounted) return null;
    final image = MemoryImage(b);
    var ok = true;
    await precacheImage(image, context, onError: (_, _) => ok = false);
    return ok ? image : null;
  }

  Future<void> _loadConditions({bool refresh = false}) async {
    final d = _data;
    if (d == null) return;
    setState(() => _conditionsLoading = true);
    try {
      final c = await loadConditions(AppScope.of(context), d, refresh: refresh);
      if (mounted) setState(() => _conditions = c);
    } catch (e) {
      if (mounted) setState(() => _conditions = null);
    } finally {
      if (mounted) setState(() => _conditionsLoading = false);
    }
  }

  /// Replays the trip in about two minutes, so there's time to see each drift.
  int _defaultSpeed(TripData d) {
    final secs = d.trip.stats.duration.inSeconds;
    var best = 0;
    for (var i = 0; i < _speeds.length; i++) {
      if ((secs / _speeds[i] - 120).abs() < (secs / _speeds[best] - 120).abs()) best = i;
    }
    return best;
  }

  // ---- Replay ----

  void _togglePlay() {
    final d = _data!;
    final s = d.trip.stats;
    HapticFeedback.selectionClick();
    if (_playing) {
      _ticker.stop();
      setState(() => _playing = false);
      _mapKey.currentState?.setReplayTime(_replayT, speed: _speeds[_speedIndex]);
      return;
    }
    var t = _replayT ?? s.startMs;
    if (t >= s.endMs) t = s.startMs;
    _seek(t, playing: true);
    _lastTick = null;
    _ticker.start();
    setState(() => _playing = true);
    if (_sheet.isAttached && _sheet.size > 0.36) {
      _sheet.animateTo(0.3, duration: const Duration(milliseconds: 400), curve: Curves.easeOutCubic);
    }
  }

  void _stopReplay() {
    _ticker.stop();
    _momentTimer?.cancel();
    setState(() {
      _playing = false;
      _replayT = null;
      _moment = null;
      _photo = null;
      _turns.seek(null);
    });
    _mapKey.currentState?.setReplayTime(null);
  }

  void _seek(int t, {bool playing = false}) {
    final d = _data!;
    _replayT = t;
    _nextCatch = d.catches.indexWhere((c) => (c.event.t ?? 0) > t);
    if (_nextCatch < 0) _nextCatch = d.catches.length;
    _plan(_speeds[_speedIndex]);
    _turns.seek(t);
    _ahead?.prepare(_turns.next);
    _photo = null;
    _mapKey.currentState?.setReplayTime(t, speed: _speeds[_speedIndex], playing: playing);
  }

  void _tick(Duration elapsed) {
    final d = _data!;
    final s = d.trip.stats;
    final dt = _lastTick == null ? Duration.zero : elapsed - _lastTick!;
    _lastTick = elapsed;
    final map = _mapKey.currentState;
    final from = _replayT ?? s.startMs, speed = _speeds[_speedIndex];
    _plan(speed);
    if (!_turns.step(elapsed, from, _Show(this, speed))) return;
    // slower for a short walk, and never past its start or end in one step
    final edge = _ways.where((w) => w.t > from).firstOrNull?.t;
    int t = from + math.max<int>(1, (dt.inMicroseconds * replaySpeed(_ways, from, s.endMs, speed) / 1000).round());
    if (edge != null && t > edge) t = edge;
    final view = map?.nextView(from, speed);
    if (view != null && t > view) t = view;
    final stop = _turns.stopAt;
    if (stop != null && t > stop) t = stop;
    if (t >= s.endMs) {
      t = s.endMs;
      if (_turns.stopAt == null) { // a photo from the very end still comes up
        _ticker.stop();
        setState(() => _playing = false);
      }
    }
    // Catch moments.
    while (_nextCatch < d.catches.length && (d.catches[_nextCatch].event.t ?? 0) <= t) {
      final c = d.catches[_nextCatch++];
      if (c.event.t != null) _showMoment(c);
    }
    _replayT = _turns.at = t;
    map?.setReplayTime(t, speed: speed, playing: _playing);
  }

  bool? _showPhoto(int? i) {
    if (i == null) {
      setState(() => _photo = null);
      return null;
    }
    final ahead = _ahead;
    if (ahead == null || !ahead.settled(i)) return null;
    final image = ahead.image(i);
    ahead.prepare(i + 1);
    if (image == null) return false;
    setState(() => _photo = (_replayPhotos[i].$2, image));
    return true;
  }

  void _showMoment(StoredCatch c) {
    HapticFeedback.mediumImpact();
    _momentTimer?.cancel();
    setState(() => _moment = c);
    _momentTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _moment = null);
    });
  }

  // ---- Actions ----

  Future<void> _shareGpx() async {
    final d = _data!;
    final local = d.trip.stats.start;
    String two(int n) => n.toString().padLeft(2, '0');
    final name = 'trip-${local.year}${two(local.month)}${two(local.day)}-${two(local.hour)}${two(local.minute)}';
    final gpx = buildGpx(
      name: '${Fmt.tripName(local)}, ${Fmt.dayShort(local)}',
      points: d.points,
      catches: [for (final c in d.catches) c.event],
    );
    final dir = await getTemporaryDirectory();
    final f = File(p.join(dir.path, '$name.gpx'));
    await f.writeAsString(gpx, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(f.path, mimeType: 'application/gpx+xml')],
        subject: '${Fmt.tripName(local)}, ${Fmt.dayLong(local)}',
      ),
    );
  }

  /// Shares a link that plays this session in any phone's browser, so
  /// anglers without the app (Matt, on an iPhone) can watch it
  /// (web/replay/index.html, docs/replay.md).
  Future<void> _sendReplay() async {
    final d = _data!, client = AppScope.of(context).httpClient;
    var link = replayLinkWithin(
      points: d.points,
      catches: [for (final c in d.catches) c.event],
      anglers: tripAnglers(d.trip.stats.catchesByAngler),
      maxLength: shortenerMaxLength,
      ways: await tripWays(d, client),
    );
    final local = d.trip.stats.start;
    // A short is.gd link; if that fails (no signal, too long), the long link
    // that carries the session itself still works.
    try {
      link = await shortenLink(link);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Sending the long link instead. $e')));
      }
    }
    // A picture of the final score goes with the link, so the message is the
    // teaser before the tap (lib/ui/score_card.dart). The link still goes on its own if that fails.
    XFile? card;
    try {
      final session = replaySessionFrom(
        points: d.points,
        catches: [for (final c in d.catches) c.event],
        anglers: tripAnglers(d.trip.stats.catchesByAngler),
      );
      final png = await renderScoreCard(
        session,
        day: Fmt.dayLong(local),
        sub: '${Fmt.time(local)} to ${Fmt.time(d.trip.stats.end)} · ${Fmt.distance(d.trip.stats.distanceM)}${_ashore ? '' : ' on the water'}',
      );
      final dir = await getTemporaryDirectory();
      final f = File(p.join(dir.path, 'fishing-score-${d.trip.stats.startMs}.png'));
      await f.writeAsBytes(png, flush: true);
      card = XFile(f.path, mimeType: 'image/png');
    } catch (_) {
      card = null;
    }
    if (!mounted) return;
    await SharePlus.instance.share(
      ShareParams(
        text: 'Replay of ${Fmt.dayLong(local)}: $link',
        subject: 'Fishing replay, ${Fmt.dayLong(local)}',
        files: card == null ? null : [card],
      ),
    );
  }

  /// Opens this trip's replay in the phone's browser, where "Make a video"
  /// records it as an MP4 to send to Matt (docs/replay.md). The long link
  /// carries the session itself, so it needs no shortener. It's also copied,
  /// in case the browser doesn't open.
  Future<void> _makeVideo() async {
    final d = _data!, client = AppScope.of(context).httpClient;
    final link = replayLinkWithin(
      points: d.points,
      catches: [for (final c in d.catches) c.event],
      anglers: tripAnglers(d.trip.stats.catchesByAngler),
      maxLength: 100000,
      ways: await tripWays(d, client),
    );
    await Clipboard.setData(ClipboardData(text: link));
    final opened = await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(opened
          ? 'Opened the replay in your browser. Tap Make a video there.'
          : "Couldn't open the browser. The replay link is copied: paste it into Chrome."),
    ));
  }

  /// The score review for the big screen: this session, its day, trip and year.
  /// Every trip's catches while the all-time heat map is on, or null.
  List<StoredCatch>? _allTime;

  Future<void> _toggleAllTime() async {
    if (_allTime != null) {
      setState(() => _allTime = null);
      return;
    }
    final all = await AppScope.of(context).repo.placedCatches();
    if (mounted) setState(() => _allTime = all);
  }

  void _judgeFish() => Navigator.of(context).push(FishJudgingScreen.route(widget.tripId));

  void _tvReview() => Navigator.of(context).push(TvReviewScreen.route(widget.tripId));

  void _focusCatch(StoredCatch c) {
    HapticFeedback.selectionClick();
    if (_sheet.isAttached) {
      _sheet.animateTo(0.7, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
    }
    Future<void>.delayed(const Duration(milliseconds: 380), () {
      final ctx = _catchKeys[c.id]?.currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 400), alignment: 0.1);
      }
    });
  }

  Future<void> _askPhotos() async {
    final access = _photos?.access;
    if (access == PhotoAccess.denied || access == PhotoAccess.limited) {
      await PhotoService.openSettings(); // _life looks again on the way back
    } else {
      await PhotoService.request();
    }
    await _loadPhotos();
  }

  // ---- Build ----

  @override
  Widget build(BuildContext context) {
    final d = _data;
    if (d == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: _loaded
              ? MessageView(
                  icon: Icons.error_outline_rounded,
                  title: 'Couldn\'t open this trip',
                  body: _loadError?.toString() ?? 'It may have been merged into another trip by a later sync.',
                )
              : const CircularProgressIndicator(),
        ),
      );
    }
    final h = MediaQuery.sizeOf(context).height;
    final cs = Theme.of(context).colorScheme;
    final top = MediaQuery.paddingOf(context).top;
    final game = tripGameOf(d, fromHome: _hasHome);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // Light status bar icons on the pictures, which are dark in both themes.
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: TripMap(key: _mapKey, data: d, bottomPadding: h * _sheetInitial, onCatchTap: _focusCatch, ways: _ways, allTime: _allTime),
            ),
            Positioned(
              top: top + 8,
              left: 12,
              child: _RoundButton(
                icon: Icons.arrow_back_rounded,
                tooltip: 'Back',
                onTap: () => Navigator.of(context).pop(),
              ),
            ),
            // Catch moment banner during the replay.
            Positioned(
              top: top + 68,
              left: 16,
              right: 16,
              child: Center(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  transitionBuilder: (child, a) => FadeTransition(
                    opacity: a,
                    child: SlideTransition(
                      position: Tween(begin: const Offset(0, -0.4), end: Offset.zero).animate(a),
                      child: child,
                    ),
                  ),
                  child: _moment == null
                      ? const SizedBox.shrink()
                      : MomentBanner(key: ValueKey(_moment!.id), data: d, c: _moment!),
                ),
              ),
            ),
            // A photo from the trip, as the replay reaches it.
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: _photo == null
                      ? const SizedBox.shrink()
                      : ReplayPhoto(
                          key: ValueKey(_photo!.$1.id),
                          asset: _photo!.$1,
                          at: d.trip.stats.at,
                          image: _photo!.$2,
                          bottom: _sheetInitial * 0.75),
                ),
              ),
            ),
            DraggableScrollableSheet(
              controller: _sheet,
              initialChildSize: _sheetInitial,
              minChildSize: 0.2,
              maxChildSize: 0.94,
              snap: true,
              snapSizes: const [0.3, _sheetInitial, 0.94],
              builder: (context, scroll) => Material(
                color: Theme.of(context).brightness == Brightness.light ? kWarmBackground : cs.surface,
                elevation: 8,
                shadowColor: Colors.black54,
                surfaceTintColor: cs.surfaceTint,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                clipBehavior: Clip.antiAlias,
                child: CustomScrollView(
                  controller: scroll,
                  slivers: [
                    SliverToBoxAdapter(child: _sheetHeader(d)),
                    SliverToBoxAdapter(child: _replayBar(d)),
                    // The game first, so who won shows without scrolling.
                    if (d.catches.isNotEmpty)
                      SliverToBoxAdapter(
                        child: TripScoreboard(game: game, part: tripDayPart(d)),
                      ),
                    SliverToBoxAdapter(child: _stats(d)),
                    if (game.awards.isNotEmpty) ...[
                      SliverToBoxAdapter(child: _sectionTitle('Every award', game.awards.length)),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        sliver: SliverToBoxAdapter(
                          child: AwardsCard(game: game, catches: d.catches, at: d.trip.stats.at),
                        ),
                      ),
                    ],
                    SliverToBoxAdapter(child: _catchesHeader(d)),
                    if (_photos != null && _photos!.access != PhotoAccess.granted && d.catches.isNotEmpty)
                      SliverToBoxAdapter(child: _photoPrompt()),
                    if (d.catches.isEmpty)
                      SliverToBoxAdapter(child: _noCatches())
                    else
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        sliver: SliverList.separated(
                          itemCount: d.catches.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 12),
                          itemBuilder: (_, i) {
                            final c = d.catches[i];
                            return CatchCard(
                              key: _catchKeys.putIfAbsent(c.id, GlobalKey.new),
                              catchItem: c,
                              number: d.catches.take(i + 1).where((x) => x.angler == c.angler).length,
                              tripStartMs: d.trip.stats.startMs,
                              at: d.trip.stats.at,
                              photos: _photos?.byCatch[c.id] ?? const [],
                              conditions: c.time == null ? null : _conditions?.forCatch(c),
                              conditionsLoading: _conditionsLoading,
                              conditionsError: _conditions?.error,
                              onRetryConditions: () => _loadConditions(refresh: true),
                              awards: game.forCatch(i),
                            );
                          },
                        ),
                      ),
                    if ((_photos?.unmatched.length ?? 0) > 0)
                      SliverToBoxAdapter(child: _photoNote(
                          '${_photos!.unmatched.length} other ${_photos!.unmatched.length == 1 ? 'photo' : 'photos'} from this trip, not near a catch')),
                    if (_photos?.access == PhotoAccess.granted && _photos?.none != null)
                      SliverToBoxAdapter(child: _photoNote('No photos. ${_photos!.none}')),
                    SliverToBoxAdapter(child: _footer(d)),
                  ],
                ),
              ),
            ),
            // Over the sheet too, so it can be reached with the sheet right up.
            Positioned(
              top: top + 8,
              right: 12,
              child: TripMenu(actions: [
                (icon: Icons.tv_rounded, label: 'TV review', onTap: _tvReview),
                (icon: Icons.emoji_events_outlined, label: 'Biggest fish', onTap: _judgeFish),
                (icon: Icons.send_rounded, label: 'Send replay', onTap: _sendReplay),
                (icon: Icons.movie_creation_outlined, label: 'Make video', onTap: _makeVideo),
                (
                  icon: _allTime == null ? Icons.local_fire_department_outlined : Icons.local_fire_department_rounded,
                  label: _allTime == null ? 'Show all-time heat map' : 'Hide all-time heat map',
                  onTap: _toggleAllTime,
                ),
                // a playing replay has the camera
                (
                  icon: Icons.center_focus_strong_rounded,
                  label: 'Fit route',
                  onTap: _playing ? null : () => _mapKey.currentState?.fitRoute(),
                ),
                (icon: Icons.ios_share_rounded, label: 'Share GPX', onTap: _shareGpx),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sheetHeader(TripData d) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final s = d.trip.stats;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            Fmt.dayLong(s.start).toUpperCase(),
            style: t.labelMedium?.copyWith(color: kDayLabel, letterSpacing: 0.8, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          // A Wrap, so the counts drop below the name when there isn't room.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(Fmt.tripName(s.start), style: fredoka(24, color: cs.onSurface)),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final e in withShownAnglers(s.catchesByAngler).entries) AnglerCount(e.key, e.value)],
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${Fmt.time(s.start)} – ${Fmt.time(s.end)}',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          if (_conditionsText(d) case final text?) ...[
            const SizedBox(height: 2),
            Text(text, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          ],
          if (d.trip.source case final from?) OldTripNote(from),
        ],
      ),
    );
  }

  Widget _replayBar(TripData d) {
    final s = d.trip.stats;
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final canReplay = d.track.length > 1 && s.endMs > s.startMs;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
        decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(22)),
        child: Row(
          children: [
            IconButton.filled(
              onPressed: canReplay ? _togglePlay : null,
              iconSize: 28,
              tooltip: _playing ? 'Pause' : 'Replay trip',
              icon: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, key: ValueKey(_playing)),
              ),
            ),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: _replayTime,
                builder: (context, at, _) {
                  final now = at ?? s.startMs;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(overlayShape: SliderComponentShape.noOverlay),
                        child: Slider(
                          value: now.clamp(s.startMs, s.endMs).toDouble(),
                          min: s.startMs.toDouble(),
                          max: (s.endMs > s.startMs ? s.endMs : s.startMs + 1).toDouble(),
                          onChanged: canReplay
                              ? (v) {
                                  if (_playing) {
                                    _ticker.stop();
                                    _playing = false;
                                  }
                                  setState(() => _seek(v.round()));
                                }
                              : null,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            for (final w in [
                              Text(
                                at == null ? 'Replay' : Fmt.time(d.trip.stats.at(now)),
                                style: t.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                              if (at != null)
                                GestureDetector(
                                  onTap: _stopReplay,
                                  child: Text('Show all', style: t.labelMedium?.copyWith(color: cs.primary)),
                                )
                              else
                                Text(Fmt.duration(s.duration), style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                            ])
                              Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: w)), // large text
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            TextButton(
              onPressed: () => setState(() => _speedIndex = (_speedIndex + 1) % _speeds.length),
              style: TextButton.styleFrom(minimumSize: const Size(56, 40)),
              child: Text(
                '${_speeds[_speedIndex]}×',
                style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stats(TripData d) {
    final s = d.trip.stats;
    final b = s.bounds;
    final sun = b == null ? null : sunTimes(s.start, b.centerLat, b.centerLon);
    final moon = moonIllumination(s.start);
    String local(DateTime t) => Fmt.time(s.at(t.millisecondsSinceEpoch));
    final tiles = [
      StatTile(label: 'Duration', value: Fmt.duration(s.duration), icon: Icons.schedule_rounded),
      StatTile(label: 'Distance', value: Fmt.distance(s.distanceM), icon: Icons.route_rounded),
      if (!_ashore) StatTile(label: 'On the water', value: Fmt.duration(s.onWater), icon: Icons.directions_boat_rounded),
      StatTile(label: 'Max speed', value: Fmt.speed(s.maxSpeedKmh), icon: Icons.speed_rounded),
      if (sun?.sunrise != null && sun?.sunset != null)
        StatTile(
          label: 'Sunrise · sunset',
          value: '${local(sun!.sunrise!)} · ${local(sun.sunset!)}'.replaceAll(' am', 'a').replaceAll(' pm', 'p'),
          icon: Icons.wb_twilight_rounded,
        ),
      StatTile(label: 'Moon', value: '${moon.emoji} ${(moon.fraction * 100).round()}%', icon: Icons.dark_mode_rounded),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        children: [
          StatGrid(children: tiles),
          const SizedBox(height: 12),
          const _SpeedLegend(),
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerLeft, child: _DriftLegend(tripAnglers(d.trip.stats.catchesByAngler).take(2).toList(), walked: _ways.any((w) => w.by == By.foot))),
        ],
      ),
    );
  }

  Widget _catchesHeader(TripData d) => _sectionTitle(
    'Catches',
    d.catches.length,
    trailing: _conditionsLoading
        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
        : null,
  );

  /// A section's title in Fredoka, with how many there are.
  Widget _sectionTitle(String title, int count, {Widget? trailing}) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
      child: Row(
        children: [
          Text(title, style: fredoka(20, color: cs.onSurface)),
          const SizedBox(width: 8),
          Text(
            '$count',
            style: fredoka(20, color: cs.onSurfaceVariant, weight: FontWeight.w500),
          ),
          const Spacer(),
          ?trailing,
        ],
      ),
    );
  }

  Widget _photoPrompt() {
    final cs = Theme.of(context).colorScheme;
    final access = _photos!.access;
    final (title, body, button) = switch (access) {
      PhotoAccess.limited => (
        'Only some photos are shared',
        'To find the photos from this trip by itself, The Big League needs to see them all. In Settings, tap Permissions, '
            'then Photos and videos, then Always allow all.',
        'Open Settings',
      ),
      PhotoAccess.denied => (
        'Photo access is off',
        'To put your photos on the right catch, allow Photos for The Big League in Settings.',
        'Open Settings',
      ),
      _ => (
        'Add your photos',
        'The Big League can find the photos you took on this trip by itself, and put each on the right catch. '
            'Photos stay on your phone.',
        'Allow photo access',
      ),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Card(
        color: cs.secondaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.photo_library_rounded, color: cs.onSecondaryContainer),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700, color: cs.onSecondaryContainer),
                    ),
                    const SizedBox(height: 4),
                    Text(body, style: TextStyle(color: cs.onSecondaryContainer)),
                    const SizedBox(height: 10),
                    FilledButton.tonal(
                      onPressed: _askPhotos,
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                      child: Text(button),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _noCatches() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
    child: Text(
      'No catches on this trip. Some days are like that.',
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );

  Widget _photoNote(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );

  Widget _footer(TripData d) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 24, 16, 24 + MediaQuery.paddingOf(context).bottom),
      child: Text(
        '${d.points.length} track points · weather and marine data from Open-Meteo.com',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}

/// Under an old trip's times: which of its figures are estimates.
class OldTripNote extends StatelessWidget {
  const OldTripNote(this.source, {super.key});
  final OldSource source;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.history_rounded, size: 18, color: cs.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              switch (source) {
                OldSource.myMaps => 'From Google My Maps. Catch times and speeds are estimates.',
                OldSource.gpx => 'From a GPX file. Catch times are from where each pin sits on the track.',
              },
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface.withValues(alpha: 0.92),
      shape: const CircleBorder(),
      elevation: 3,
      shadowColor: Colors.black38,
      child: IconButton(icon: Icon(icon), tooltip: tooltip, onPressed: onTap),
    );
  }
}

/// "Jase catch #2 · 9:41 am", shown over the map as the replay passes a catch.
class MomentBanner extends StatelessWidget {
  const MomentBanner({super.key, required this.data, required this.c});
  final TripData data;
  final StoredCatch c;
  @override
  Widget build(BuildContext context) {
    final color = anglerColor(c.angler);
    final n = data.catches.takeWhile((x) => x.id != c.id).where((x) => x.angler == c.angler).length + 1;
    final t = Theme.of(context).textTheme;
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(99),
      elevation: 6,
      shadowColor: color.withValues(alpha: 0.5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.phishing_rounded, color: Colors.white, size: 22),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '${c.angler} catch #$n',
                style: t.titleMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(Fmt.time(data.trip.stats.at(c.time!.millisecondsSinceEpoch)), style: t.bodyMedium?.copyWith(color: Colors.white.withValues(alpha: 0.9))),
            ),
          ],
        ),
      ),
    );
  }
}

class _DriftLegend extends StatelessWidget {
  const _DriftLegend(this.anglers, {this.walked = false});
  final List<String> anglers;
  final bool walked;
  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      children: [
        Text('Drifts, by who caught more', style: style),
        for (final (c, name) in [for (final a in anglers) (driftColor(a), a), (kDriftTie, 'Tie'), (kDriftNone, 'No fish'), if (walked) (kWalk, 'On foot')])
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
                width: 16,
                height: 6,
                decoration: BoxDecoration(
                    color: c,
                    borderRadius: BorderRadius.circular(3),
                    // as pale as the page behind it, so it has the track's edge
                    border: c == kWalk ? Border.all(color: kTrackOutline) : null)),
            const SizedBox(width: 6),
            Text(name, style: style),
          ]),
      ],
    );
  }
}

class _SpeedLegend extends StatelessWidget {
  const _SpeedLegend();
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Text('Motoring: slow', style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            height: 6,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              gradient: LinearGradient(colors: [for (final (_, c) in speedRamp) c]),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text('${speedRamp.last.$1.round()}+ km/h', style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
      ],
    );
  }
}

class _Show implements ReplayShow {
  _Show(this.screen, this.speed);
  final _TripScreenState screen;
  final int speed;
  TripMapState? get _map => screen._mapKey.currentState;
  @override
  bool get starting => _map?.starting ?? false;
  @override
  bool get cutDue => _map?.cutDue(speed) ?? false;
  @override
  bool cut() => _map?.cut(speed) ?? true;
  @override
  bool? photo(int? i) => screen._showPhoto(i);
}
