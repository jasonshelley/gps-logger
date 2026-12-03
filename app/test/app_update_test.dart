import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:catch_log/data/database.dart';
import 'package:catch_log/data/repository.dart';
import 'package:catch_log/update/app_update.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _apk = List<int>.generate(300000, (i) => (i * 7) & 0xFF);
final _apkSha = sha256.convert(_apk).toString();

Map<String, dynamic> _release(String tag, {bool beta = false, String? sha, int? size, String apk = 'catch-log-x.apk'}) => {
      'tag_name': tag,
      'draft': false,
      'prerelease': beta,
      'body': beta ? 'Beta build of PR #9: Dim screen\n\nmore' : 'Stable build from main.',
      'published_at': '2026-12-03T06:00:00Z',
      'assets': [
        {'name': 'firmware.bin', 'size': 10, 'browser_download_url': 'https://x/firmware.bin'},
        {
          'name': apk,
          'size': size ?? _apk.length,
          'browser_download_url': 'https://x/$tag.apk',
          'digest': 'sha256:${sha ?? _apkSha}',
        },
      ],
    };

class _FakeInstaller implements InstallerPlatform {
  int code = 123;
  bool canInstall = true;
  final installed = <String>[];
  final _statuses = StreamController<(String, String?)>.broadcast();

  @override
  Future<InstalledApp> info() async =>
      InstalledApp(versionCode: code, versionName: '0.1.0-b$code', canInstall: canInstall);
  @override
  Future<void> install(String apkPath) async => installed.add(apkPath);
  @override
  Future<void> openInstallSettings() async {}
  @override
  Future<void> openUrl(String url) async {}
  @override
  Stream<(String, String?)> get statuses => _statuses.stream;
  void say(String s, [String? m]) => _statuses.add((s, m));
}

void main() {
  sqfliteFfiInit();

  group('releases', () {
    test('reads app releases and skips the rest', () {
      final list = AppRelease.listFromJson([
        _release('0.1.0-b123'),
        _release('0.1.0-pr9-b126', beta: true),
        {..._release('0.1.0-b130'), 'draft': true},
        _release('v-something'),
        _release('0.1.0-b131', apk: 'other.apk'),
      ]);
      expect(list.map((r) => r.tag), ['0.1.0-b123', '0.1.0-pr9-b126']);
      expect(list[1].build, 126);
      expect(list[1].beta, isTrue);
      expect(list[1].sha256, _apkSha);
      expect(list[1].summary, 'Beta build of PR #9: Dim screen');
    });

    test('picks the highest newer build on the channel', () {
      final list = AppRelease.listFromJson([
        _release('0.1.0-b123'),
        _release('0.1.0-pr9-b126', beta: true),
        _release('0.1.0-b124'),
      ]);
      expect(pickUpdate(list, current: 120, beta: false)!.build, 124);
      expect(pickUpdate(list, current: 120, beta: true)!.build, 126);
      expect(pickUpdate(list, current: 124, beta: false), isNull);
      // On a beta, a lower stable build is never offered (no downgrades).
      expect(pickUpdate(list, current: 126, beta: false), isNull);
    });
  });

  group('updater', () {
    late Directory tmp;
    late Repository repo;
    late _FakeInstaller platform;
    var apiCalls = 0;
    var body = <Map<String, dynamic>>[];
    var now = DateTime.utc(2026, 12, 3, 10);

    AppUpdater make() {
      final client = MockClient.streaming((req, _) async {
        if (req.url.host == 'api.github.com') {
          apiCalls++;
          return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), 200);
        }
        return http.StreamedResponse(Stream.fromIterable([_apk.sublist(0, 100000), _apk.sublist(100000)]), 200);
      });
      return AppUpdater(
          repo: repo, client: client, platform: platform, downloadDir: Directory('${tmp.path}/updates'), clock: () => now);
    }

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('upd');
      final db = await openAppDatabase(factory: databaseFactoryFfi, path: '${tmp.path}/catch_log.db');
      repo = Repository(db, logDir: Directory('${tmp.path}/logs'));
      platform = _FakeInstaller();
      apiCalls = 0;
      body = [_release('0.1.0-b124'), _release('0.1.0-pr9-b126', beta: true)];
      now = DateTime.utc(2026, 12, 3, 10);
    });

    tearDown(() => tmp.delete(recursive: true));

    test('finds a stable update, then a beta once beta is on', () async {
      final u = make();
      await u.check();
      expect(u.phase, UpdatePhase.available);
      expect(u.update!.build, 124);
      await u.setBeta(true);
      expect(u.update!.build, 126);
      expect(await repo.updateBeta(), isTrue);
    });

    test('checks on start at most every 6 hours', () async {
      final u = make();
      await u.checkIfDue();
      await u.checkIfDue();
      expect(apiCalls, 1);
      now = now.add(const Duration(hours: 7));
      await make().checkIfDue();
      expect(apiCalls, 2);
    });

    test('downloads, checks the SHA-256 and hands the APK to Android', () async {
      final u = make();
      await u.check();
      await u.install();
      expect(u.phase, UpdatePhase.installing);
      expect(platform.installed, hasLength(1));
      expect(await File(platform.installed.single).readAsBytes(), _apk);
      platform.say('cancelled');
      await Future<void>.delayed(Duration.zero);
      expect(u.phase, UpdatePhase.available);
    });

    test('refuses a download that doesn\'t match the digest', () async {
      body = [_release('0.1.0-b124', sha: 'ab' * 32)];
      final u = make();
      await u.check();
      await u.install();
      expect(u.phase, UpdatePhase.failed);
      expect(u.error, contains('checksum'));
      expect(platform.installed, isEmpty);
    });

    test('asks for the install permission first', () async {
      platform.canInstall = false;
      final u = make();
      await u.check();
      await u.install();
      expect(u.phase, UpdatePhase.needsPermission);
      platform.canInstall = true;
      await u.resumed();
      expect(u.phase, UpdatePhase.installing);
    });

    test('says when Android refuses another key', () async {
      final u = make();
      await u.check();
      await u.install();
      platform.say('conflict', 'INSTALL_FAILED_UPDATE_INCOMPATIBLE');
      await Future<void>.delayed(Duration.zero);
      expect(u.phase, UpdatePhase.failed);
      expect(u.error, contains('same key'));
    });

    test('a quiet check with no signal stays quiet', () async {
      final u = AppUpdater(
          repo: repo,
          client: MockClient((_) async => throw const SocketException('no signal')),
          platform: platform,
          downloadDir: Directory('${tmp.path}/updates'),
          clock: () => now);
      await u.checkIfDue();
      expect(u.phase, UpdatePhase.idle);
      await u.check();
      expect(u.phase, UpdatePhase.failed);
      expect(u.error, contains('signal'));
    });
  });
}
