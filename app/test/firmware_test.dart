import 'dart:convert';
import 'dart:io';

import 'package:catch_log/ble/protocol.dart';
import 'package:catch_log/data/database.dart';
import 'package:catch_log/firmware/firmware.dart';
import 'package:catch_log/sync/logger_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_logger.dart';

final _phone = Uint8List.fromList(List.generate(16, (i) => i + 1));

Uint8List _image(int size) => Uint8List.fromList(List.generate(size, (i) => (i * 31 + 7) & 0xFF));

Future<(FakeLogger, LoggerSession)> _connect({Duration stall = const Duration(seconds: 15)}) async {
  final logger = FakeLogger();
  final s = LoggerSession(logger, stallTimeout: stall);
  await s.hello(_phone);
  return (logger, s);
}

class _Assets extends CachingAssetBundle {
  _Assets(this.files);
  final Map<String, List<int>> files;
  @override
  Future<ByteData> load(String key) async {
    final f = files[key];
    if (f == null) throw StateError('no $key');
    return ByteData.sublistView(Uint8List.fromList(f));
  }
}

void main() {
  group('protocol', () {
    test('decodes FW_INFO', () {
      final b = Uint8List.fromList([
        Evt.fwInfo, 108, 0, 0, 0, 0, 0, 0x30, 0, 1, 2, 1, ...ascii.encode('9e2fd91'), //
      ]);
      final e = decodeEvent(b) as FwInfoEvent;
      expect(e.build, 108);
      expect(e.maxSize, 0x300000);
      expect(e.slot, 1);
      expect(e.result, UpdateResult.rolledBack);
      expect(e.keyReady, isTrue);
      expect(e.version, '9e2fd91');
    });

    test('encodes OTA_BEGIN', () {
      expect(encodeOtaBegin(0x01020304, 108, allowOlder: true), [0x21, 4, 3, 2, 1, 108, 0, 0, 0, 1]);
    });
  });

  group('update against a fake logger', () {
    test('sends the whole image within the window and installs it', () async {
      final (logger, s) = await _connect();
      final img = _image(50000);
      var last = 0;
      await s.updateFirmware(img, 101, logger.goodSignature, onProgress: (sent, total) {
        expect(sent, greaterThanOrEqualTo(last));
        expect(total, img.length);
        last = sent;
      });
      expect(last, img.length);
      expect(logger.installed, img);
      expect(logger.fwBuild, 101);
      expect(logger.otaFastWrites, logger.otaWrites); // all data went without response
      expect((await s.fwInfo()).build, 101);
    });

    test('a build that isn\'t newer is refused unless asked for', () async {
      final (logger, s) = await _connect();
      await expectLater(s.updateFirmware(_image(1000), 99, logger.goodSignature),
          throwsA(isA<TransferException>().having((e) => e.loggerError, 'code', 22)));
      await s.updateFirmware(_image(1000), 99, logger.goodSignature, allowOlder: true);
      expect(logger.fwBuild, 99);
    });

    test('a bad signature is refused and nothing is installed', () async {
      final (logger, s) = await _connect();
      await expectLater(s.updateFirmware(_image(5000), 101, Uint8List.fromList([1, 2, 3])),
          throwsA(isA<TransferException>().having((e) => e.loggerError, 'code', 25)));
      expect(logger.installed, isNull);
      expect(logger.fwBuild, 100);
    });

    test('low battery and no key are reported in plain words', () async {
      final (logger, s) = await _connect();
      logger.batteryOk = false;
      await expectLater(s.updateFirmware(_image(100), 101, logger.goodSignature),
          throwsA(isA<TransferException>().having((e) => e.message, 'message', contains('battery'))));
      logger.batteryOk = true;
      logger.keyReady = false;
      await expectLater(s.updateFirmware(_image(100), 101, logger.goodSignature),
          throwsA(isA<TransferException>().having((e) => e.message, 'message', contains('cable'))));
    });

    test('a flash error part way stops the update, and it can start again', () async {
      final (logger, s) = await _connect();
      logger.otaFailAt = 20000;
      final img = _image(40000);
      await expectLater(s.updateFirmware(img, 101, logger.goodSignature),
          throwsA(isA<TransferException>().having((e) => e.loggerError, 'code', 24)));
      expect(logger.sent.last, Cmd.abort);
      await s.updateFirmware(img, 101, logger.goodSignature);
      expect(logger.installed, img);
    });

    test('a dropped link fails cleanly', () async {
      final (logger, s) = await _connect();
      logger.otaDisconnectAt = 10000;
      await expectLater(s.updateFirmware(_image(40000), 101, logger.goodSignature),
          throwsA(isA<TransferException>().having((e) => e.message, 'message', contains('disconnected'))));
      expect(logger.installed, isNull);
    });

    test('no acknowledgements means the update stalls instead of hanging', () async {
      final (logger, s) = await _connect(stall: const Duration(milliseconds: 200));
      logger.otaAckSilently = true;
      await expectLater(s.updateFirmware(_image(40000), 101, logger.goodSignature),
          throwsA(isA<TransferException>().having((e) => e.message, 'message', contains('stalled'))));
    });
  });

  group('firmware files', () {
    final img = _image(3000);
    final json = {'version': 'abc1234', 'build': 108, 'signature': '3044aabb', 'size': img.length};

    test('the bundled firmware is read from the assets', () async {
      final f = await FirmwareBundle.load(
          bundle: _Assets({
        'assets/firmware/firmware.json': utf8.encode(jsonEncode(json)),
        'assets/firmware/firmware.bin': img,
      }));
      expect(f!.build, 108);
      expect(f.version, 'abc1234');
      expect(f.signature, [0x30, 0x44, 0xaa, 0xbb]);
      expect(f.bytes, img);
    });

    test('a build made by hand carries no firmware', () async {
      expect(
          await FirmwareBundle.load(
              bundle: _Assets({'assets/firmware/firmware.json': utf8.encode('{"version": null}')})),
          isNull);
      // firmware.json says there's an image, but the size doesn't match.
      expect(
          await FirmwareBundle.load(
              bundle: _Assets({
            'assets/firmware/firmware.json': utf8.encode(jsonEncode(json)),
            'assets/firmware/firmware.bin': img.sublist(1),
          })),
          isNull);
    });

    test('the store keeps the newest builds', () async {
      final dir = await Directory.systemTemp.createTemp('fw');
      addTearDown(() => dir.delete(recursive: true));
      final store = FirmwareStore(dir, keep: 2);
      for (final b in [105, 108, 106]) {
        await store.add(FirmwareImage(build: b, version: 'v$b', bytes: img, signature: Uint8List.fromList([b])));
      }
      expect(await store.builds(), [108, 106]);
      final got = await store.get(106);
      expect(got!.version, 'v106');
      expect(got.signature, [106]);
      expect(got.bytes, img);
    });
  });

  test('the database is backed up before a schema upgrade', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('db');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/catch_log.db';
    final old = await databaseFactoryFfi.openDatabase(path, options: OpenDatabaseOptions(version: 3, onCreate: (db, _) {}));
    await old.close();
    await backupBeforeUpgrade(databaseFactoryFfi, path);
    expect(File('$path.v3.bak').existsSync(), isTrue);

    // Already on the current schema: no backup.
    final dir2 = await Directory.systemTemp.createTemp('db');
    addTearDown(() => dir2.delete(recursive: true));
    final current = await openAppDatabase(factory: databaseFactoryFfi, path: '${dir2.path}/catch_log.db');
    await current.close();
    await backupBeforeUpgrade(databaseFactoryFfi, '${dir2.path}/catch_log.db');
    expect(dir2.listSync().where((f) => f.path.endsWith('.bak')), isEmpty);
  });
}
