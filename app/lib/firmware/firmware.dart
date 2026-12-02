import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// A logger firmware image, signed by the GitHub build (docs/releases.md).
class FirmwareImage {
  const FirmwareImage({required this.build, required this.version, required this.bytes, required this.signature});

  /// The build number: updates over Bluetooth only install a higher one,
  /// unless the app asks for an older one on purpose (a rollback).
  final int build;

  /// The git commit it was built from, as the logger's details page shows it.
  final String version;
  final Uint8List bytes;

  /// ECDSA P-256 signature (DER) over SHA-256(image) + build.
  final Uint8List signature;

  String get label => 'build $build ($version)';
}

Uint8List _hex(String s) {
  final out = Uint8List(s.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(s.substring(2 * i, 2 * i + 2), radix: 16);
  }
  return out;
}

String _toHex(Uint8List b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// Reads firmware.json's fields into an image, or null if it describes no
/// usable firmware (a build made by hand, or one without a signature).
FirmwareImage? _fromJson(Map<String, dynamic> j, Uint8List bytes) {
  final build = j['build'], version = j['version'], sig = j['signature'];
  if (build is! int || version is! String || sig is! String || sig.isEmpty) return null;
  final size = j['size'];
  if (size is int && size != bytes.length) return null;
  return FirmwareImage(build: build, version: version, bytes: bytes, signature: _hex(sig));
}

/// The firmware that GitHub Actions bundled into this app build
/// (`assets/firmware/`). Builds made by hand carry none.
class FirmwareBundle {
  static Future<FirmwareImage?> load({AssetBundle? bundle}) async {
    final b = bundle ?? rootBundle;
    try {
      final j = jsonDecode(await b.loadString('assets/firmware/firmware.json', cache: false));
      if (j is! Map<String, dynamic>) return null;
      final data = await b.load('assets/firmware/firmware.bin');
      return _fromJson(j, data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    } catch (_) {
      return null; // no firmware.bin in this build
    }
  }
}

/// Firmware this app has carried before, kept so the logger can be put back
/// on an earlier build. Each app update brings a new image; the newest
/// [keep] are kept.
class FirmwareStore {
  FirmwareStore(this.dir, {this.keep = 4});

  final Directory dir;
  final int keep;

  File _bin(int build) => File(p.join(dir.path, 'fw-$build.bin'));
  File _json(int build) => File(p.join(dir.path, 'fw-$build.json'));

  Future<void> add(FirmwareImage img) async {
    await dir.create(recursive: true);
    if (!await _json(img.build).exists()) {
      await _bin(img.build).writeAsBytes(img.bytes, flush: true);
      await _json(img.build).writeAsString(jsonEncode({
        'build': img.build,
        'version': img.version,
        'size': img.bytes.length,
        'signature': _toHex(img.signature),
      }));
    }
    final all = await builds();
    for (final b in all.skip(keep)) {
      for (final f in [_bin(b), _json(b)]) {
        if (await f.exists()) await f.delete();
      }
    }
  }

  /// Stored build numbers, newest first.
  Future<List<int>> builds() async {
    if (!await dir.exists()) return [];
    final out = <int>[];
    await for (final f in dir.list()) {
      final m = RegExp(r'fw-(\d+)\.json$').firstMatch(f.path);
      if (m != null) out.add(int.parse(m.group(1)!));
    }
    out.sort((a, b) => b.compareTo(a));
    return out;
  }

  Future<FirmwareImage?> get(int build) async {
    try {
      final j = jsonDecode(await _json(build).readAsString());
      if (j is! Map<String, dynamic>) return null;
      return _fromJson(j, await _bin(build).readAsBytes());
    } catch (_) {
      return null;
    }
  }

  /// Every stored image, newest first.
  Future<List<FirmwareImage>> all() async {
    final out = <FirmwareImage>[];
    for (final b in await builds()) {
      final img = await get(b);
      if (img != null) out.add(img);
    }
    return out;
  }
}
