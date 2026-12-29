import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart' show ThumbnailSize;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../core/review_server.dart';
import '../data/repository.dart';
import '../data/session_photos.dart';
import '../data/tv_review.dart';
import '../main.dart';
import 'format.dart';
import 'session_photos_screen.dart';
import 'theme.dart';
import 'trip_extras.dart';
import 'widgets.dart';

const _channel = MethodChannel('catch_log/review');

Future<void> _keepAwake(bool on) =>
    _channel.invokeMethod<void>('keepAwake', {'on': on}).catchError((_) {});

/// The TV score review of a session, its day, its trip and its year
/// (docs/tv-review.md): how to get it on the TV, then the review itself. The
/// phone serves the page to its own screen and, if asked, to a browser on the
/// same Wi-Fi.
class TvReviewScreen extends StatefulWidget {
  const TvReviewScreen({super.key, required this.tripId, this.pickPhotos = _pick, this.findPhotos = true});
  final int tripId;

  /// Opens the phone's file picker, which also reaches OneDrive and Google
  /// Photos. Tests pass their own.
  final Future<List<XFile>> Function() pickPhotos;

  /// Look in the gallery (tests have none).
  final bool findPhotos;

  static Future<List<XFile>> _pick() => openFiles(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'Photos', extensions: ['jpg', 'jpeg'], mimeTypes: ['image/jpeg']),
        ],
      );

  static Route<void> route(int tripId) => MaterialPageRoute(builder: (_) => TvReviewScreen(tripId: tripId));

  @override
  State<TvReviewScreen> createState() => _TvReviewScreenState();
}

class _TvReviewScreenState extends State<TvReviewScreen> {
  late final Repository _repo;
  bool _started = false;
  bool _loaded = false;
  String? _error;

  TripData? _open;
  List<TripData> _group = const [];
  List<Trip> _all = const [];
  HomeSetting? _home;
  List<Shot> _shots = const []; // every photo from the dates of these sessions
  Map<String, bool> _choices = {};

  /// Photos taken in a session are in the review unless unticked, others from
  /// that day only if ticked. One added by hand was already chosen.
  bool _isUsed(Shot s) =>
      _choices[s.key] ?? (s.file != null || _group.any((d) => photoInSession(s.takenMs, d.trip)));
  List<Shot> get _used => [for (final s in _shots) if (_isUsed(s)) s];
  PhotoAccess _access = PhotoAccess.granted;

  ReviewServer? _server;
  String? _address;
  String? _castHelp;
  String _asset = '', _ground = '';
  Uint8List _font = Uint8List(0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _repo = AppScope.of(context).repo;
    unawaited(_load());
  }

  @override
  void dispose() {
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
      _font = (await rootBundle.load('assets/fonts/Fredoka.ttf')).buffer.asUint8List();
      _all = all;
      _home = home;
      _open = open;
      _group = group;
      await _findPhotos();
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _loaded = true);
  }

  /// Photos from the dates of these sessions: the gallery's, then any added by hand
  /// that the gallery doesn't have.
  Future<void> _findPhotos() async {
    final shots = <Shot>[];
    if (widget.findPhotos) {
      try {
        _access = await PhotoService.current();
        for (final a in await PhotoService.onDays([for (final d in _group) d.trip])) {
          shots.add(Shot('gallery/${a.id}', a.createDateTime.millisecondsSinceEpoch,
              () => a.thumbnailDataWithSize(const ThumbnailSize(1600, 1600), quality: 88),
              small: () => a.thumbnailDataWithSize(const ThumbnailSize(300, 300))));
        }
      } catch (_) {
        _access = PhotoAccess.denied; // the review works without photos
      }
    }
    final have = {for (final s in shots) s.takenMs ~/ 1000};
    final dir = _repo.reviewPhotoDir;
    if (await dir.exists()) {
      await for (final f in dir.list()) {
        final ms = int.tryParse(p.basename(f.path).split('-').first);
        if (f is File && ms != null && have.add(ms ~/ 1000)) {
          shots.add(Shot('added/${p.basename(f.path)}', ms, f.readAsBytes, file: f));
        }
      }
    }
    shots.removeWhere((s) => !_group.any((d) => photoOnDay(s.takenMs, d.trip)));
    shots.sort((a, b) => a.takenMs.compareTo(b.takenMs));
    _shots = shots;
    _choices = await _repo.photoChoices();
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
              if (_isUsed(s)) ReviewPhoto(s.takenMs, 'p/$i'),
          ],
        );

  Future<ReviewServer> _serve() async => _server ??= await ReviewServer.start(
        page: () => reviewPage(_asset, ground: _ground, font: _font, data: _data),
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

  Future<void> _cast() async {
    final how = await _channel.invokeMethod<String>('cast').catchError((_) => 'none');
    if (!mounted) return;
    setState(() => _castHelp = switch (how) {
          'home' => 'In Google Home, open your Chromecast and tap Cast my screen. Then come back here and tap Start.',
          'settings' => 'Pick your TV there, then come back here and tap Start.',
          _ => 'Get the Google Home app, open your Chromecast in it and tap Cast my screen. Then tap Start here.',
        });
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
      await _findPhotos();
    }
  }

  Future<void> _toggle(Shot s) async {
    _choices[s.key] = !_isUsed(s);
    await _repo.setPhotoChoices(_choices);
  }

  Future<void> _choosePhotos() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SessionPhotosScreen(
        trips: [for (final d in _group) d.trip],
        shots: () => _shots,
        used: _isUsed,
        access: () => _access,
        onToggle: _toggle,
        onAllow: _allowPhotos,
        onAdd: _addPhotos,
        refresh: _findPhotos,
      ),
    ));
    if (mounted) setState(() {});
  }

  /// Copies picked photos into the app, for ones the gallery no longer holds.
  Future<void> _addPhotos() async {
    try {
      final files = await widget.pickPhotos();
      if (files.isEmpty) return;
      var undated = 0, elsewhere = 0;
      final place = placeOf(_open!.trip);
      for (final f in files) {
        final bytes = await f.readAsBytes();
        final at = photoTaken(f.name, bytes, place: place);
        if (at == null) {
          undated++;
        } else if (!_group.any((d) => photoOnDay(at.millisecondsSinceEpoch, d.trip))) {
          elsewhere++;
        } else {
          await _repo.reviewPhotoDir.create(recursive: true);
          await File(p.join(_repo.reviewPhotoDir.path, '${at.millisecondsSinceEpoch}-${bytes.length}.jpg'))
              .writeAsBytes(bytes, flush: true);
        }
      }
      await _findPhotos();
      if (undated + elsewhere > 0) {
        _say([
          if (elsewhere > 0) '${_photos(elsewhere)} from another date.',
          if (undated > 0) '${_photos(undated)} with no date.',
          'Left out.',
        ].join(' '));
      }
    } catch (e) {
      _say("Couldn't add the photos: $e");
    }
    if (mounted) setState(() {});
  }

  Future<void> _removeAdded() async {
    for (final s in _shots) {
      try {
        await s.file?.delete();
      } on FileSystemException {
        // already gone
      }
    }
    await _findPhotos();
    if (mounted) setState(() {});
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
    final added = _shots.where((s) => s.file != null).length;
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
      children: [
        Text(Fmt.dayLong(start), style: t.headlineSmall),
        const SizedBox(height: 4),
        Text([
          Fmt.tripName(start),
          if (_group.length > 1) '${_group.length} sessions in the trip',
          _used.isEmpty ? 'no photos' : _photos(_used.length),
        ].join(' · ')),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _play,
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('Start'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
        ),
        const SizedBox(height: 16),
        _Panel(
          icon: Icons.cast_rounded,
          title: 'With a Chromecast',
          text: _castHelp ?? "Cast this phone's screen first, then tap Start. The phone is the remote.",
          child: OutlinedButton(onPressed: _cast, child: const Text('Cast to the TV')),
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
        _Panel(
          icon: Icons.photo_library_rounded,
          title: 'Photos',
          text: 'Each photo comes up when the boat reaches the time it was taken. '
              'One from before or after the session comes at its start or end.',
          child: Wrap(
            spacing: 8,
            children: [
              OutlinedButton(onPressed: _choosePhotos, child: const Text('Choose photos')),
              if (added > 0) TextButton(onPressed: _removeAdded, child: Text('Remove $added added')),
            ],
          ),
        ),
      ],
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.icon, required this.title, required this.text, required this.child});
  final IconData icon;
  final String title;
  final String text;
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
            Text(text),
            const SizedBox(height: 12),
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
