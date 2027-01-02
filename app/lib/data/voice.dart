import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

/// The commentator's voice (docs/tv-review.md, "The commentator"): Kokoro, which
/// can say any name or number, on the phone itself. The lines are never sent
/// anywhere. Only the voice is fetched, once.
///
/// It's slower than talking on an older phone, so every line is made before the
/// replay and kept.
class VoiceStore {
  VoiceStore(this.dir, this.client);
  final Directory dir;
  final http.Client client;

  static const _from = 'https://huggingface.co/csukuangfj/kokoro-int8-multi-lang-v1_0/resolve/d384ef19c482b7ada4a247f3441a652c9c3a7c87/';
  static const _files = [
    ('tokens.txt', 687, '6ebb6bb288f20f3ae8d004d3c2ca27697da27c037d75e81a60e2a6a663f95425'),
    ('espeak-ng-data/lang/gmw/en', 140, '4605d5330801de3641c6e366d15f129ea1f5ffbce8722642aba01ace07ab9c83'),
    ('espeak-ng-data/lang/gmw/en-US', 257, '41534c2a22df5dd4f1052ff9e1a33a3ea7bff5a26b5c02bdad5ba8ddb7524704'),
    ('espeak-ng-data/lang/gmw/en-GB-x-rp', 249, 'd0625af7f58561b1b8cf96fd7f93eee6553bcb3eadb9020ae0757bf96e5115e5'),
    ('espeak-ng-data/en_dict', 166944, '71bd330ba8a2e3e8076e631508208ef49449d6147c17b7bd2b4b1e1468292e35'),
    ('espeak-ng-data/intonations', 2040, '3f8af65fd3eda9759a10f021d61361c120871f463515229c925995c7f90918cc'),
    ('espeak-ng-data/phondata', 550424, '4e0288957874029a8c3c9f41a8f517ad4bf18127046decbdd4b9d1d6807ce3a3'),
    ('espeak-ng-data/phonindex', 39074, '3ca7b8fa3b42624e4b0f152707e7a39245fce569aa99ea47c055d9e622fcf0c4'),
    ('espeak-ng-data/phontab', 55796, '886f3fa402cb0ba73d483aa8ad000af47a6b7cc06293c75a97913fba68a530f6'),
    ('lexicon-gb-en.txt', 6366635, 'c4cbb37316f62210dff52718a7afcaae24f50c032cc75ab47ae67b831d1049e7'),
    ('voices.bin', 28200960, '1c5a5b983d3d50d8586d437a51f3faa2da7919ce76a013c081e65671a3447c29'),
    ('model.int8.onnx', 114260535, '6bd8278f9da7ef00b4efba1478b05a8d284187dc3de441685ffe23e96c13ec61'),
  ];
  static int get bytes => _files.fold(0, (n, f) => n + f.$2);

  Directory get _model => Directory(p.join(dir.path, 'model'));
  Directory get _said => Directory(p.join(dir.path, 'said'));
  File get _done => File(p.join(_model.path, 'done'));
  Future<bool> get here => _done.exists();

  /// Gets the voice, carrying on where the last try stopped. [progress] is from 0 to 1.
  Future<void> fetch(void Function(double progress) progress) async {
    var had = 0;
    for (final (name, size, hash) in _files) {
      final file = File(p.join(_model.path, name)), part = File('${file.path}.part');
      if (!await file.exists() || await file.length() != size) {
        await file.parent.create(recursive: true);
        var at = await part.exists() ? await part.length() : 0;
        if (at > size) at = 0;
        if (at < size) {
          final ask = http.Request('GET', Uri.parse('$_from$name'));
          if (at > 0) ask.headers['range'] = 'bytes=$at-';
          final r = await client.send(ask).timeout(const Duration(seconds: 30));
          if (r.statusCode != 200 && r.statusCode != 206) throw HttpException('The download answered ${r.statusCode}');
          if (r.statusCode == 200) at = 0; // the whole of it again
          final out = part.openWrite(mode: at > 0 ? FileMode.append : FileMode.write);
          try {
            await for (final b in r.stream.timeout(const Duration(seconds: 30))) {
              out.add(b);
              at += b.length;
              progress((had + at) / bytes);
            }
          } finally {
            await out.close();
          }
        }
        if ((await sha256.bind(part.openRead()).first).toString() != hash) {
          await part.delete();
          throw const HttpException("The voice didn't arrive whole");
        }
        await part.rename(file.path);
      }
      had += size;
      progress(had / bytes);
    }
    await _done.writeAsString('1');
  }

  File _of(String text) => File(p.join(_said.path, '${md5.convert(utf8.encode('$_speaker $_speed $text'))}.wav'));
  Future<bool> has(String text) => _of(text).exists();
  Future<Uint8List?> wav(String text) async {
    final f = _of(text);
    return await f.exists() ? f.readAsBytes() : null;
  }

  Future<void> keep(String text, Uint8List wav) async {
    await _said.create(recursive: true);
    final f = _of(text), t = File('${f.path}.part');
    await t.writeAsBytes(wav);
    await t.rename(f.path); // whole or not at all
  }

  /// Keeps the newest [most] lines: about 200 KB each.
  Future<void> tidy({int most = 400}) async {
    if (!await _said.exists()) return;
    final l = [await for (final f in _said.list()) if (f is File) (f, (await f.stat()).modified)]..sort((a, b) => b.$2.compareTo(a.$2));
    for (final (f, _) in l.skip(most)) {
      await f.delete();
    }
  }

  Speaker speaker() => Speaker._(_model.path);
}

const _speaker = 26; // bm_george: the voice Jason heard in the trial clips
const _speed = .94;

/// Says lines one at a time, away from the app's own work so nothing stutters.
class Speaker {
  Speaker._(this._model);
  final String _model;
  SendPort? _to;
  Isolate? _isolate;

  /// [text] as a WAV.
  Future<Uint8List> say(String text) async {
    if (_to == null) {
      final hello = ReceivePort();
      _isolate = await Isolate.spawn(_work, (hello.sendPort, _model), onError: hello.sendPort);
      final first = await hello.first;
      if (first is! SendPort) throw StateError('The voice would not start: $first');
      _to = first;
    }
    final back = ReceivePort();
    _isolate!.addErrorListener(back.sendPort);
    _isolate!.addOnExitListener(back.sendPort);
    _to!.send((back.sendPort, text));
    final r = await back.first;
    back.close();
    if (r is! TransferableTypedData) throw StateError("The voice couldn't say a line: $r");
    return r.materialize().asUint8List();
  }

  /// Frees the memory it takes: about half a gigabyte.
  void close() {
    _to?.send(null);
    _to = null;
    _isolate = null;
  }

  static void _work((SendPort, String) a) {
    final (to, model) = a;
    so.initBindings();
    String at(String f) => p.join(model, f);
    final tts = so.OfflineTts(so.OfflineTtsConfig(
      model: so.OfflineTtsModelConfig(
        kokoro: so.OfflineTtsKokoroModelConfig(
          model: at('model.int8.onnx'),
          voices: at('voices.bin'),
          tokens: at('tokens.txt'),
          dataDir: at('espeak-ng-data'),
          lexicon: at('lexicon-gb-en.txt'),
        ),
        numThreads: math.max(2, math.min(4, Platform.numberOfProcessors ~/ 2)),
        debug: false,
      ),
      maxNumSenetences: 1,
    ));
    final jobs = ReceivePort();
    to.send(jobs.sendPort);
    jobs.listen((m) {
      if (m is! (SendPort, String)) {
        tts.free();
        jobs.close();
        return;
      }
      final (back, text) = m;
      final a = tts.generate(text: text, sid: _speaker, speed: _speed);
      back.send(a.samples.isEmpty ? 'nothing said' : TransferableTypedData.fromList([wavOf(a.samples, a.sampleRate)]));
    });
  }
}

/// [samples] (-1 to 1) as a 16-bit WAV, without the silence at the ends.
Uint8List wavOf(Float32List samples, int rate) {
  const quiet = .01;
  var a = samples.indexWhere((x) => x.abs() > quiet), z = samples.lastIndexWhere((x) => x.abs() > quiet);
  if (a < 0) (a, z) = (0, samples.length - 1);
  a = math.max(0, a - rate ~/ 50);
  z = math.min(samples.length - 1, z + rate ~/ 12);
  final n = z - a + 1, d = ByteData(44 + n * 2);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      d.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  d.setUint32(4, 36 + n * 2, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  d.setUint32(16, 16, Endian.little);
  d.setUint16(20, 1, Endian.little);
  d.setUint16(22, 1, Endian.little);
  d.setUint32(24, rate, Endian.little);
  d.setUint32(28, rate * 2, Endian.little);
  d.setUint16(32, 2, Endian.little);
  d.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  d.setUint32(40, n * 2, Endian.little);
  for (var i = 0; i < n; i++) {
    d.setInt16(44 + i * 2, (samples[a + i] * 32767).round().clamp(-32768, 32767), Endian.little);
  }
  return d.buffer.asUint8List();
}
