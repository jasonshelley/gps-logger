import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../data/repository.dart';

/// The app updating itself from GitHub Releases, in place of Obtainium
/// (docs/releases.md, "App updates").
///
/// GitHub Actions publishes a stable release for every push to main and a
/// beta (pre-release) for every pull request. Each tag ends in `-b<build>`,
/// and the build is also the APK's version code, so the newest release is
/// the one with the highest build. Android refuses an APK signed with any
/// key but the installed app's, and the app also checks the APK's SHA-256
/// against the digest GitHub publishes for it.

const githubRepo = 'jasonshelley/gps-logger';
const releasesPage = 'https://github.com/$githubRepo/releases';
const _releasesApi = 'https://api.github.com/repos/$githubRepo/releases?per_page=30';

/// How often the app asks GitHub on its own. "Check now" always asks.
const checkEvery = Duration(hours: 1);

final _apkName = RegExp(r'^catch-log-.*\.apk$');
final _buildInTag = RegExp(r'-b(\d+)$');

class AppRelease {
  const AppRelease({
    required this.tag,
    required this.build,
    required this.beta,
    required this.notes,
    required this.apkUrl,
    required this.apkSize,
    required this.sha256,
    this.published,
  });

  final String tag;
  final int build;
  final bool beta;
  final String notes;
  final String apkUrl;
  final int apkSize;

  /// Lower-case hex, or null if GitHub gave no digest.
  final String? sha256;
  final DateTime? published;

  /// The first line of the notes, e.g. "Beta build of PR #9: ...".
  String get summary => notes.trim().split('\n').first.trim();

  /// Reads one release from the GitHub API, or null if it isn't an app
  /// release (a draft, no APK, or no build number in its tag).
  static AppRelease? fromJson(Map<String, dynamic> j) {
    if (j['draft'] == true) return null;
    final tag = j['tag_name'];
    if (tag is! String) return null;
    final m = _buildInTag.firstMatch(tag);
    if (m == null) return null;
    final assets = j['assets'];
    if (assets is! List) return null;
    for (final a in assets) {
      if (a is! Map<String, dynamic>) continue;
      final name = a['name'];
      final url = a['browser_download_url'];
      final size = a['size'];
      if (name is! String || !_apkName.hasMatch(name) || url is! String || size is! int) continue;
      final digest = a['digest'];
      return AppRelease(
        tag: tag,
        build: int.parse(m.group(1)!),
        beta: j['prerelease'] == true,
        notes: (j['body'] as String?) ?? '',
        apkUrl: url,
        apkSize: size,
        sha256: digest is String && digest.startsWith('sha256:') ? digest.substring(7).toLowerCase() : null,
        published: DateTime.tryParse((j['published_at'] as String?) ?? ''),
      );
    }
    return null;
  }

  static List<AppRelease> listFromJson(Object? json) => [
        if (json is List)
          for (final r in json)
            if (r is Map<String, dynamic>) ?AppRelease.fromJson(r),
      ];
}

/// The release to update to: the highest build newer than [current], from
/// stable releases only unless [beta].
AppRelease? pickUpdate(List<AppRelease> releases, {required int current, required bool beta}) {
  AppRelease? best;
  for (final r in releases) {
    if (r.beta && !beta) continue;
    if (r.build <= current) continue;
    if (best == null || r.build > best.build) best = r;
  }
  return best;
}

// ---- The Android side (android/.../AppInstaller.kt) ----

class InstalledApp {
  const InstalledApp({required this.versionCode, required this.versionName, required this.canInstall});
  final int versionCode;
  final String versionName;

  /// Whether Android lets this app install updates ("Install unknown apps").
  final bool canInstall;
}

abstract class InstallerPlatform {
  Future<InstalledApp> info();
  Future<void> openInstallSettings();
  Future<void> install(String apkPath);
  Future<void> openUrl(String url);

  /// What Android's installer says: confirm, success, cancelled, conflict,
  /// incompatible, storage or failed, with its message.
  Stream<(String, String?)> get statuses;
}

class ChannelInstaller implements InstallerPlatform {
  ChannelInstaller() {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'installStatus') {
        final a = Map<String, dynamic>.from(call.arguments as Map);
        _statuses.add((a['status'] as String, a['message'] as String?));
      }
    });
  }

  static const _ch = MethodChannel('catch_log/installer');
  final _statuses = StreamController<(String, String?)>.broadcast();

  @override
  Future<InstalledApp> info() async {
    final m = Map<String, dynamic>.from(await _ch.invokeMethod('info') as Map);
    return InstalledApp(
      versionCode: (m['versionCode'] as num).toInt(),
      versionName: (m['versionName'] as String?) ?? '?',
      canInstall: m['canInstall'] == true,
    );
  }

  @override
  Future<void> openInstallSettings() => _ch.invokeMethod('openInstallSettings');

  @override
  Future<void> install(String apkPath) => _ch.invokeMethod('install', {'path': apkPath});

  @override
  Future<void> openUrl(String url) => _ch.invokeMethod('openUrl', {'url': url});

  @override
  Stream<(String, String?)> get statuses => _statuses.stream;
}

// ---- The updater ----

enum UpdatePhase {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  needsPermission, // Android hasn't allowed this app to install apps yet
  installing, // handed to Android; it may ask to confirm
  failed,
}

class AppUpdater extends ChangeNotifier {
  AppUpdater({
    required this.repo,
    required this.client,
    required this.platform,
    required this.downloadDir,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now {
    _sub = platform.statuses.listen(_onStatus);
  }

  final Repository repo;
  final http.Client client;
  final InstallerPlatform platform;
  final Directory downloadDir;
  final DateTime Function() _now;
  StreamSubscription<(String, String?)>? _sub;

  UpdatePhase phase = UpdatePhase.idle;
  String? error;
  InstalledApp? installed;
  bool beta = false;
  DateTime? checkedAt;

  /// The newest release for this channel, newer than the installed app.
  AppRelease? update;

  int received = 0;
  bool _starting = false;
  File? _apk;

  bool get busy =>
      phase == UpdatePhase.checking || phase == UpdatePhase.downloading || phase == UpdatePhase.installing;

  void _set(UpdatePhase p, {String? err}) {
    debugPrint('[update] ${p.name}${err != null ? ': $err' : ''}');
    phase = p;
    error = err;
    notifyListeners();
  }

  Future<void> _loadState() async {
    installed ??= await platform.info();
    beta = await repo.updateBeta();
    checkedAt = await repo.updateCheckedAt();
  }

  /// Asks GitHub if [checkEvery] has passed since the last time. Quiet: a
  /// failure (no signal on the boat) leaves the phase as it was.
  Future<void> checkIfDue() async {
    try {
      await _loadState();
      final last = checkedAt;
      if (last != null && _now().difference(last) < checkEvery) return;
      await check(quiet: true);
    } catch (e) {
      debugPrint('[update] start-up check: $e');
    }
  }

  /// Asks GitHub for the newest release on this channel.
  Future<void> check({bool quiet = false}) async {
    if (busy) return;
    _set(UpdatePhase.checking);
    try {
      await _loadState();
      final res = await client.get(Uri.parse(_releasesApi), headers: {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'catch-log-app',
      }).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) throw HttpException('GitHub said ${res.statusCode}');
      final releases = AppRelease.listFromJson(jsonDecode(res.body));
      final now = _now();
      await repo.setUpdateCheckedAt(now);
      checkedAt = now;
      update = pickUpdate(releases, current: installed!.versionCode, beta: beta);
      _set(update == null ? UpdatePhase.upToDate : UpdatePhase.available);
    } catch (e) {
      if (quiet) {
        _set(update == null ? UpdatePhase.idle : UpdatePhase.available);
      } else {
        _set(UpdatePhase.failed, err: _describe(e));
      }
    }
  }

  Future<void> setBeta(bool on) async {
    await repo.setUpdateBeta(on);
    beta = on;
    update = null;
    notifyListeners();
    await check();
  }

  /// Downloads [update], checks it, and hands it to Android.
  Future<void> install() async {
    final r = update;
    if (r == null || busy || _starting) return;
    _starting = true;
    try {
      installed = await platform.info();
      if (!installed!.canInstall) {
        _set(UpdatePhase.needsPermission);
        return;
      }
      final apk = await download(r);
      _set(UpdatePhase.installing);
      await platform.install(apk.path);
    } catch (e) {
      _set(UpdatePhase.failed, err: _describe(e));
    } finally {
      _starting = false;
    }
  }

  /// Opens Android's "Install unknown apps" switch for this app. Call
  /// [install] again when the user comes back.
  Future<void> openInstallSettings() => platform.openInstallSettings();

  Future<void> openReleasesPage() => platform.openUrl(releasesPage);

  /// Called when the app comes back to the front: picks up a permission the
  /// user has just granted, or looks for an update.
  Future<void> resumed() async {
    if (phase != UpdatePhase.needsPermission) return checkIfDue();
    installed = await platform.info();
    if (installed!.canInstall) await install();
  }

  /// Downloads the APK into [downloadDir] and checks its size and SHA-256.
  /// A file already downloaded and checked is used again.
  Future<File> download(AppRelease r) async {
    await downloadDir.create(recursive: true);
    await for (final f in downloadDir.list()) {
      if (f is File && p.basename(f.path) != 'catch-log-${r.tag}.apk') await f.delete();
    }
    final file = File(p.join(downloadDir.path, 'catch-log-${r.tag}.apk'));
    if (await file.exists() && await file.length() == r.apkSize && await _matches(file, r)) {
      return _apk = file;
    }
    _set(UpdatePhase.downloading);
    received = 0;
    final res = await client.send(_get(r.apkUrl));
    if (res.statusCode != 200) throw HttpException('GitHub said ${res.statusCode}');
    final sink = file.openWrite();
    final hashOut = _DigestSink();
    final hasher = sha256.startChunkedConversion(hashOut);
    var lastNotify = 0;
    try {
      await for (final chunk in res.stream.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        hasher.add(chunk);
        received += chunk.length;
        if (received - lastNotify > 256 * 1024) {
          lastNotify = received;
          notifyListeners();
        }
      }
    } finally {
      await sink.close();
    }
    hasher.close();
    if (received != r.apkSize) {
      await file.delete();
      throw const HttpException('The download was cut short');
    }
    final want = r.sha256;
    if (want != null && hashOut.value.toString() != want) {
      await file.delete();
      throw const FormatException('The download doesn\'t match GitHub\'s checksum');
    }
    notifyListeners();
    return _apk = file;
  }

  Future<bool> _matches(File f, AppRelease r) async {
    final want = r.sha256;
    if (want == null) return true;
    return (await sha256.bind(f.openRead()).first).toString() == want;
  }

  void _onStatus((String, String?) s) {
    final (status, message) = s;
    switch (status) {
      case 'confirm':
      case 'success': // the app is replaced and restarts before this matters
        return;
      case 'cancelled':
        _set(UpdatePhase.available);
      case 'conflict':
        _set(UpdatePhase.failed,
            err: 'Android refused it: it isn\'t signed with the same key as this app. ${message ?? ''}'.trim());
      case 'storage':
        _set(UpdatePhase.failed, err: 'Not enough free space on the phone.');
      default:
        _set(UpdatePhase.failed, err: 'Android couldn\'t install it${message == null ? '.' : ': $message'}');
    }
    final apk = _apk;
    if (apk != null && status != 'cancelled') {
      apk.delete().catchError((_) => apk);
    }
  }

  String _describe(Object e) {
    if (e is SocketException || e is TimeoutException || e is http.ClientException) {
      return 'Couldn\'t reach GitHub. Check the phone has signal or Wi-Fi.';
    }
    if (e is HttpException) return e.message;
    if (e is FormatException) return e.message;
    if (e is PlatformException) return e.message ?? e.code;
    return '$e';
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

http.Request _get(String url) =>
    http.Request('GET', Uri.parse(url))..headers['User-Agent'] = 'catch-log-app';

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
