import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart' show ThumbnailSize;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../core/commentary.dart';
import '../core/conditions.dart';
import '../core/review_server.dart';
import '../core/ways.dart';
import '../data/repository.dart';
import '../data/review_bottom.dart';
import '../data/trip_ways.dart';
import '../data/tv_review.dart';
import '../data/voice.dart';
import '../main.dart';
import 'cast_panel.dart';
import 'format.dart';
import 'map_style.dart';
import 'theme.dart';
import 'trip_extras.dart';
import 'widgets.dart';

const _channel = MethodChannel('catch_log/review');

Future<void> _keepAwake(bool on) =>
    _channel.invokeMethod<void>('keepAwake', {'on': on}).catchError((_) {});

/// One photo for the review.
class _Shot {
  const _Shot(this.atMs, this.read);
  final int atMs; // when in the session it comes up
  final Future<Uint8List?> Function() read;
}

/// The TV score review of a session, its day, its trip and its year
/// (docs/tv-review.md): how to get it on the TV, then the review itself. The
/// phone serves the page to its own screen and, if asked, to a browser on the
/// same Wi-Fi.
class TvReviewScreen extends StatefulWidget {
  const TvReviewScreen({super.key, required this.tripId, this.findPhotos = true});
  final int tripId;

  /// Look in the gallery (tests have none).
  final bool findPhotos;

  static Route<void> route(int tripId) => MaterialPageRoute(builder: (_) => TvReviewScreen(tripId: tripId));

  @override
  State<TvReviewScreen> createState() => _TvReviewScreenState();
}

class _TvReviewScreenState extends State<TvReviewScreen> {
  late final Repository _repo;
  late final http.Client _http;
  final _ways = <int, List<Way>>{};
  bool _started = false;
  bool _loaded = false;
  String? _error;

  TripData? _open;
  List<TripData> _group = const [];
  List<Trip> _all = const [];
  HomeSetting? _home;
  List<_Shot> _shots = const []; // in the order they come up
  PhotoAccess _access = PhotoAccess.granted;

  // The commentator: what's said over each session, by trip, and who says it.
  final _talk = <int, Talk>{};
  Future<void> _talkReady = Future.value();
  VoiceStore? _voice;
  bool _voiceHere = false, _making = false, _playing = false, _gone = false;
  double? _fetching; // how much of the voice has come
  String? _voiceTrouble;
  int _made = 0, _toMake = 0;
  final _better = <int>{}; // the trips the better voice reads, on the page that's up. The phone's own reads the rest
  final _phoneSaid = <String, Future<Uint8List?>>{};
  String? _noPhotos; // why there are none

  ReviewServer? _server;
  String? _address;
  String _asset = '', _ground = '', _beds = '[]';
  Uint8List _font = Uint8List(0);
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: () {
      // back from the phone's Settings, perhaps with photo access
      if (_loaded && _access != PhotoAccess.granted) unawaited(_lookAgain());
    });
  }

  Future<void> _lookAgain() async {
    await _findPhotos();
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _repo = AppScope.of(context).repo;
    _http = AppScope.of(context).httpClient;
    unawaited(_load());
  }

  @override
  void dispose() {
    _gone = true;
    _life.dispose();
    unawaited(_server?.close());
    unawaited(_keepAwake(false));
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final all = await _repo.trips();
      final home = await _repo.home();
      final open = await _repo.tripData(widget.tripId);
      final group = <TripData>[];
      if (open != null) {
        for (final t in tripGroup(all, open.trip, home)) {
          final d = t.id == open.trip.id ? open : await _repo.tripData(t.id);
          if (d != null) group.add(d);
        }
      }
      _asset = await rootBundle.loadString('assets/review/index.html', cache: false);
      _ground = await rootBundle.loadString('assets/review/ground.json', cache: false);
      _beds = await rootBundle.loadString('assets/review/beds.json', cache: false);
      _font = (await rootBundle.load('assets/fonts/Fredoka.ttf')).buffer.asUint8List();
      _all = all;
      _home = home;
      _open = open;
      _group = group;
      for (final d in group) {
        // Car, on foot or boat. Worked out by the time it plays, or it's the boat.
        unawaited(tripWays(d, _http).then((w) => _ways[d.trip.id] = w));
      }
      _talkReady = _workOutTalk();
      unawaited(_talkReady.then((_) => _setUpVoice()));
      await _findPhotos();
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _loaded = true);
  }

  /// What the commentator says over each of these sessions. Without it the review plays as it always did.
  Future<void> _workOutTalk() async {
    try {
      final services = AppScope.of(context), ground = jsonDecode(_ground);
      final fish = <String, int>{};
      for (final d in _group) {
        for (final c in d.catches) {
          fish[c.angler] = (fish[c.angler] ?? 0) + 1;
        }
      }
      final two = reviewAnglers(AnglerStyle.shown, fish).$1;
      final known = <int, Session>{};
      Future<Session?> session(Trip t) async {
        if (known[t.id] case final s?) return s;
        final mine = _group.where((d) => d.trip.id == t.id).firstOrNull, d = mine ?? await _repo.tripData(t.id);
        if (d == null || d.points.length < 2) return null;
        HourlySeries? w;
        try {
          // earlier trips say what the wind was only if it's on the phone already
          w = mine != null
              ? (await loadConditions(services, d).timeout(const Duration(seconds: 8)))?.weather
              : HourlySeries.fromJson((await _repo.cachedConditions(t.id))?['weather'] as String?);
        } catch (_) {
          // no signal: nothing is said about the wind
        }
        return known[t.id] = talkSession(d, two, await tripWays(d, _http), wind: (ms) {
          final kn = w?.at('wind_speed_10m', ms), from = w?.nearest('wind_direction_10m', ms);
          return kn == null || from == null ? null : (kn: kn, from: from);
        });
      }

      // the one that's open first: it's the one that plays first
      for (final d in [_open!, for (final d in _group) if (d.trip.id != widget.tripId) d]) {
        if (_gone) return;
        final s = await session(d.trip), before = <Session>[];
        final trips = tripsBefore(_all, d.trip);
        for (final t in trips.skip(trips.length > _mostBefore ? trips.length - _mostBefore : 0)) {
          if (await session(t) case final b?) before.add(b);
        }
        if (s == null) continue;
        final c = d.trip.stats.bounds;
        final place = c == null ? null : placeNear(ground, c.centerLat, c.centerLon);
        _talk[d.trip.id] = Talk(
          commentary(s, earlier: before, anglers: two, place: place, bottom: c == null ? null : await bottomAt(_beds, c, d.trip.stats.start)),
          [for (final b in before) ...b.fish],
        );
      }
    } catch (e) {
      debugPrint('No commentary: $e');
    }
  }

  static const _mostBefore = 40;

  Future<void> _setUpVoice() async {
    if (_talk.values.every((t) => t.lines.isEmpty)) return;
    try {
      final v = VoiceStore(Directory(p.join((await getApplicationSupportDirectory()).path, 'voice')), _http);
      final here = await v.here;
      if (!mounted) return;
      setState(() {
        _voice = v;
        _voiceHere = here;
      });
      if (here) await _makeLines();
    } catch (_) {
      // nowhere to keep a voice: the phone's own reads the lines
    }
  }

  Future<void> _getVoice() async {
    final v = _voice;
    if (v == null || _fetching != null) return;
    setState(() {
      _fetching = 0;
      _voiceTrouble = null;
    });
    try {
      await v.fetch((x) {
        if (mounted && x - _fetching! >= .005) setState(() => _fetching = x);
      });
      _voiceHere = true;
    } catch (e) {
      _voiceTrouble = "The voice didn't come all the way. It carries on from there when you try again.";
    }
    _fetching = null;
    if (!mounted) return;
    setState(() {});
    if (_voiceHere) await _makeLines();
  }

  /// Makes every line these sessions need, the open one's first. Not while it plays: that has to stay smooth.
  Future<void> _makeLines() async {
    final v = _voice;
    if (v == null || _making || _gone) return;
    _making = true;
    final speaker = v.speaker();
    try {
      final all = <String>{for (final t in _talk.values) for (final l in t.lines) l.spoken};
      final todo = [for (final z in all) if (!await v.has(z)) z];
      _toMake = todo.length;
      _made = 0;
      for (final z in todo) {
        if (_gone || _playing || (_server?.shared ?? false)) break;
        if (mounted) setState(() {});
        await v.keep(z, await speaker.say(z));
        _made++;
      }
      await v.tidy();
    } catch (e) {
      _voiceTrouble = "The voice couldn't get the lines ready, so the phone's own voice reads them.";
      debugPrint('Commentary: $e');
    } finally {
      speaker.close();
      _making = false;
      if (_made >= _toMake) _toMake = 0;
      if (mounted) setState(() {});
    }
  }

  /// One voice for the whole of a session: the phone's own until every line is made.
  Future<void> _chooseVoices() async {
    for (final MapEntry(key: id, value: t) in _talk.entries) {
      var all = _voiceHere;
      for (final l in t.lines) {
        all = all && await _voice!.has(l.spoken);
      }
      all ? _better.add(id) : _better.remove(id);
    }
  }

  Future<Uint8List?> _say(int session, int line) async {
    final trips = [for (final d in _group) if (d.points.length > 1) d.trip.id]; // as reviewData counts them
    final id = session >= 0 && session < trips.length ? trips[session] : null, lines = _talk[id]?.lines;
    if (lines == null || line < 0 || line >= lines.length) return null;
    final z = lines[line].spoken;
    if (_better.contains(id)) return _voice?.wav(z);
    return _phoneSaid[z] ??= _channel.invokeMethod<Uint8List>('speak', {'text': z}).then<Uint8List?>((b) => b, onError: (_) => null);
  }

  /// These sessions' photos: the gallery's, then any that were added by hand
  /// (possible until b264) and that the gallery doesn't have.
  Future<void> _findPhotos() async {
    final shots = <_Shot>[];
    if (widget.findPhotos) {
      try {
        _noPhotos = null;
        var thatDay = 0;
        _access = await PhotoService.current();
        for (final f in await PhotoService.matched(_group, all: _all, onDates: (n) => thatDay = n)) {
          shots.add(_Shot(f.atMs, () => f.asset.thumbnailDataWithSize(const ThumbnailSize(1600, 1600), quality: 88)));
        }
        if (shots.isEmpty && _access == PhotoAccess.granted) {
          _noPhotos = await PhotoService.whyNone([for (final d in _group) d.trip], thatDay);
        }
      } catch (e) {
        _noPhotos = PhotoService.failed(e); // the review works without photos
      }
    }
    final have = {for (final s in shots) s.atMs ~/ 1000};
    final dir = _repo.reviewPhotoDir;
    if (await dir.exists()) {
      await for (final f in dir.list()) {
        final ms = int.tryParse(p.basename(f.path).split('-').first);
        if (f is File && ms != null && have.add(ms ~/ 1000)) {
          shots.add(_Shot(ms, f.readAsBytes));
        }
      }
    }
    shots.removeWhere((s) => !_group.any((d) => photoInSession(s.atMs, d.trip)));
    shots.sort((a, b) => a.atMs.compareTo(b.atMs));
    _shots = shots;
  }

  Map<String, Object?>? get _data => _open == null
      ? null
      : reviewData(
          open: _open!,
          group: _group,
          all: _all,
          names: AnglerStyle.shown,
          home: _home,
          photos: [
            for (final (i, s) in _shots.indexed)
              ReviewPhoto(s.atMs, 'p/$i'),
          ],
          ways: _ways,
          talk: _talk,
        );

  Future<ReviewServer> _serve() async {
    await _talkReady.timeout(const Duration(seconds: 10), onTimeout: () {});
    await _chooseVoices();
    return _server ??= await ReviewServer.start(
        page: () => reviewPage(_asset, ground: _ground, beds: _beds, font: _font, data: _data, tiles: reviewTiles),
        photo: (i) async => i >= 0 && i < _shots.length ? _shots[i].read() : null,
        script: (name) async => (await rootBundle.load('assets/review/$name')).buffer.asUint8List(),
        voice: _say,
      );
  }

  void _tell(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _play() async {
    try {
      final s = await _serve();
      if (!mounted) return;
      _playing = true;
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _ReviewPlayer(url: s.localUrl)));
      _playing = false;
      if (_voiceHere) unawaited(_makeLines());
      await _keepAwake(s.shared);
    } catch (e) {
      _tell("Couldn't start the review: $e");
    }
  }

  Future<void> _share(bool on) async {
    try {
      final s = await _serve();
      s.shared = on;
      _address = on ? await wifiAddress() : null;
      if (on && _address == null) {
        s.shared = false;
        _tell('Join the same Wi-Fi as the TV first.');
      }
      await _keepAwake(s.shared);
    } catch (e) {
      _tell("Couldn't share the review: $e");
    }
    if (mounted) setState(() {});
  }

  /// The better voice: an offer until it's here, then how its lines are coming on. Nothing once they're made.
  Widget? _voicePanel() {
    if (_voice == null) return null;
    final at = _fetching;
    if (_voiceHere && !_making && _voiceTrouble == null) return null;
    final text = at != null
        ? 'Getting the voice: ${(at * 100).floor()}%. Keep this screen open.'
        : _making
            ? 'Getting the lines ready: $_made of $_toMake. Until then the phone\'s own voice reads them.'
            : _voiceTrouble ??
                "The phone's own voice reads the commentary for now. There's a better one, and it works with no signal once it's here. "
                    "It's a ${(VoiceStore.bytes / 1e6).round()} MB download, once.";
    return _Panel(
      icon: Icons.record_voice_over_rounded,
      title: 'The commentator',
      text: text,
      child: at != null || _making
          ? LinearProgressIndicator(value: at ?? (_toMake == 0 ? null : _made / _toMake))
          : _voiceHere
              ? OutlinedButton(onPressed: _makeLines, child: const Text('Try again'))
              : OutlinedButton(onPressed: _getVoice, child: Text(_voiceTrouble == null ? 'Get the voice' : 'Try again')),
    );
  }

  Future<void> _allowPhotos() async {
    if (_access == PhotoAccess.denied || _access == PhotoAccess.limited) {
      await PhotoService.openSettings();
    } else {
      await PhotoService.request();
      await _lookAgain();
    }
  }

  static String _photos(int n) => '$n ${n == 1 ? 'photo' : 'photos'}';

  @override
  Widget build(BuildContext context) {
    final body = !_loaded
        ? const Center(child: CircularProgressIndicator())
        : _error != null || _open == null || _open!.points.length < 2
            ? Center(
                child: MessageView(
                  icon: Icons.tv_off_rounded,
                  title: 'Nothing to show',
                  body: _error ?? "This session has no GPS track, so there's no map to play it on.",
                ),
              )
            : _setup();
    return Scaffold(appBar: AppBar(title: const Text('TV review')), body: body);
  }

  Widget _setup() {
    final t = Theme.of(context).textTheme;
    final start = _open!.trip.stats.start;
    final shared = _server?.shared ?? false;
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
      children: [
        Text(Fmt.dayLong(start), style: t.headlineSmall),
        const SizedBox(height: 4),
        Text([
          Fmt.tripName(start),
          if (_group.length > 1) '${_group.length} sessions in the trip',
          _shots.isEmpty ? 'no photos' : _photos(_shots.length),
        ].join(' · ')),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _play,
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('Start on this phone'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
        ),
        const SizedBox(height: 16),
        _Panel(
          icon: Icons.cast_rounded,
          title: 'With a Chromecast',
          child: CastPanel(serve: _serve, sharing: () => _address != null),
        ),
        _Panel(
          icon: Icons.language_rounded,
          title: 'With no Chromecast',
          text: shared && _address != null
              ? "Type this into the web browser on a TV or laptop on the same Wi-Fi. Keep this screen open."
              : "Play it in the web browser of a TV or laptop on the same Wi-Fi. Or plug a laptop into the TV.",
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (shared && _address != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SelectableText(_server!.urlOn(_address!), style: t.titleLarge),
                ),
              OutlinedButton(
                onPressed: () => _share(!shared),
                child: Text(shared ? 'Stop sharing' : 'Show the address'),
              ),
            ],
          ),
        ),
        // Nothing to choose: photos are found by time and place, or left out.
        // With none, it says why (Jason, 2026-12-30: "I haven't seen any photos yet").
        ?_voicePanel(),
        if (_noPhotos != null && _shots.isEmpty)
          _Panel(
            icon: Icons.photo_library_rounded,
            title: 'No photos',
            child: Text(_noPhotos!),
          ),
        if (_access != PhotoAccess.granted)
          _Panel(
            icon: Icons.photo_library_rounded,
            title: 'Photos',
            text: _access == PhotoAccess.notAsked
                ? 'Allow all photos, and the ones from these sessions come up in the review by themselves.'
                : "The Big League can't see all your photos. In Settings, tap Permissions, then Photos and videos, "
                    'then Always allow all. The ones from these sessions then come up by themselves.',
            child: OutlinedButton(
              onPressed: _allowPhotos,
              child: Text(_access == PhotoAccess.notAsked ? 'Allow photo access' : 'Open Settings'),
            ),
          ),
      ],
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.icon, required this.title, this.text, required this.child});
  final IconData icon;
  final String title;
  final String? text;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon),
              const SizedBox(width: 12),
              Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
            ]),
            const SizedBox(height: 8),
            if (text != null) ...[Text(text!), const SizedBox(height: 12)],
            child,
          ],
        ),
      ),
    );
  }
}

/// The review itself: the page, full screen and on its side, with the screen kept on.
class _ReviewPlayer extends StatefulWidget {
  const _ReviewPlayer({required this.url});
  final String url;
  @override
  State<_ReviewPlayer> createState() => _ReviewPlayerState();
}

class _ReviewPlayerState extends State<_ReviewPlayer> {
  final _web = WebViewController();

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    unawaited(_keepAwake(true));
    unawaited(_open());
  }

  Future<void> _open() async {
    await _web.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _web.setBackgroundColor(const Color(0xFF3FB6E8));
    final platform = _web.platform;
    // the horn at the start sounds without a tap first
    if (platform is AndroidWebViewController) await platform.setMediaPlaybackRequiresUserGesture(false);
    await _web.loadRequest(Uri.parse(widget.url));
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations([]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Scaffold(backgroundColor: const Color(0xFF3FB6E8), body: WebViewWidget(controller: _web));
}
