import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart' show ThumbnailSize;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../core/review_server.dart';
import '../core/ways.dart';
import '../data/repository.dart';
import '../data/trip_ways.dart';
import '../data/tv_review.dart';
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
      await _findPhotos();
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _loaded = true);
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
        );

  Future<ReviewServer> _serve() async => _server ??= await ReviewServer.start(
        page: () => reviewPage(_asset, ground: _ground, beds: _beds, font: _font, data: _data, tiles: reviewTiles),
        photo: (i) async => i >= 0 && i < _shots.length ? _shots[i].read() : null,
        script: (name) async => (await rootBundle.load('assets/review/$name')).buffer.asUint8List(),
      );

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _play() async {
    try {
      final s = await _serve();
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _ReviewPlayer(url: s.localUrl)));
      await _keepAwake(s.shared);
    } catch (e) {
      _say("Couldn't start the review: $e");
    }
  }

  Future<void> _share(bool on) async {
    try {
      final s = await _serve();
      s.shared = on;
      _address = on ? await wifiAddress() : null;
      if (on && _address == null) {
        s.shared = false;
        _say('Join the same Wi-Fi as the TV first.');
      }
      await _keepAwake(s.shared);
    } catch (e) {
      _say("Couldn't share the review: $e");
    }
    if (mounted) setState(() {});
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
