import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:catch_log/core/cast_client.dart';
import 'package:catch_log/core/review_server.dart';
import 'package:catch_log/ui/cast_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _receiver = 'urn:x-cast:com.google.cast.receiver';
const _dash = 'urn:x-cast:com.madmod.dashcast';

/// Answers as a Chromecast does: DashCast takes a moment to start.
class FakeTv {
  FakeTv(this._server) {
    _server.listen((s) {
      var b = Uint8List(0);
      void send(CastMessage m) {
        final e = m.encode();
        s.add(Uint8List.sublistView(e, 0, 3)); // in pieces, as a network may
        s.add(Uint8List.sublistView(e, 3));
      }

      void status(int id, {bool ready = false}) => send(CastMessage('receiver-0', '*', _receiver, jsonEncode({
            'type': 'RECEIVER_STATUS',
            'requestId': id,
            'status': {
              'applications': [
                if (running)
                  {
                    'appId': CastClient.app,
                    'sessionId': 's1',
                    'transportId': 't1',
                    'namespaces': [if (ready) {'name': _dash}],
                  }
              ]
            },
          })));
      s.listen((d) {
        b = Uint8List.fromList([...b, ...d]);
        while (b.length >= 4) {
          final n = ByteData.sublistView(b).getUint32(0);
          if (b.length < 4 + n) break;
          final m = CastMessage.decode(Uint8List.sublistView(b, 4, 4 + n));
          b = b.sublist(4 + n);
          final j = jsonDecode(m.payload) as Map<String, dynamic>;
          got.add((m.destination, j));
          switch (j['type']) {
            case 'LAUNCH' when refuse:
              send(CastMessage('receiver-0', m.source, _receiver, jsonEncode({'type': 'LAUNCH_ERROR', 'requestId': j['requestId']})));
            case 'LAUNCH':
              running = true;
              status(j['requestId'] as int);
              Timer(const Duration(milliseconds: 50), () => status(0, ready: true));
              send(const CastMessage('receiver-0', 'x', 'urn:x-cast:com.google.cast.tp.heartbeat', '{"type":"PING"}'));
            case 'GET_STATUS':
              status(j['requestId'] as int, ready: true);
            case 'STOP':
              running = false;
              status(j['requestId'] as int);
          }
          if (m.namespace == _dash) opened.complete(j['url'] as String);
        }
      }, onError: (_) {});
    });
  }
  final ServerSocket _server;
  final got = <(String, Map<String, dynamic>)>[];
  final opened = Completer<String>();
  bool refuse = false, running = false;

  static Future<FakeTv> start() async => FakeTv(await ServerSocket.bind('127.0.0.1', 0));
  CastDevice get device => CastDevice('Lounge', '127.0.0.1', _server.port);
  Future<CastClient> connect([CastDevice? _]) =>
      CastClient.connect(device, open: (d) => Socket.connect(d.host, d.port));
  Future<void> close() => _server.close();
}

void main() {
  setUp(() => HttpOverrides.global = null); // real connections, to this machine only

  test('a message survives the trip, letters outside English too', () {
    final long = 'Čatch 🐟' * 60;
    final e = CastMessage('a', 'b', 'urn:x', long).encode();
    expect(ByteData.sublistView(e).getUint32(0), e.length - 4);
    final m = CastMessage.decode(Uint8List.sublistView(e, 4));
    expect([m.source, m.destination, m.namespace, m.payload], ['a', 'b', 'urn:x', long]);
  });

  test('opens the address once the app on the TV is ready, and takes it off again', () async {
    final tv = await FakeTv.start();
    addTearDown(tv.close);
    final c = await tv.connect();
    await c.show('http://192.168.1.5:8080/1234/?tv');
    expect(await tv.opened.future, 'http://192.168.1.5:8080/1234/?tv');
    final (to, m) = tv.got.last;
    expect(to, 't1');
    expect([m['force'], m['sessionId']], [true, 's1']);
    expect(tv.got.any((g) => g.$2['type'] == 'PONG'), isTrue);
    await c.stop();
    expect(tv.running, isFalse);
    expect(c.isOpen, isFalse);

    // one left there by a connection that dropped
    tv.running = true;
    await (await tv.connect()).stop();
    expect(tv.running, isFalse);
  });

  test('says so when the TV refuses, or there is none', () async {
    final tv = await FakeTv.start();
    tv.refuse = true;
    final c = await tv.connect();
    await expectLater(c.show('http://x/'), throwsA(isA<CastException>()));
    await c.stop();
    await tv.close();
    await expectLater(CastClient.connect(tv.device), throwsA(isA<CastException>()));
  });

  test('the TV gets each key pressed on the phone, once', () async {
    final s = await ReviewServer.start(page: () => '', photo: (_) async => null, script: (_) async => Uint8List(0), port: 0);
    addTearDown(s.close);
    final client = HttpClient();
    Future<Map<String, dynamic>> keys([int? after]) async {
      final r = await (await client.getUrl(Uri.parse('${s.localUrl}keys${after == null ? '' : '?after=$after'}'))).close();
      return jsonDecode(await utf8.decodeStream(r)) as Map<String, dynamic>;
    }

    s.press('Enter'); // before the TV was there
    final seen = s.nextWatch();
    expect(await keys(), {'n': 1, 'keys': []});
    await seen;
    final next = keys(1);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    s.press('ArrowRight');
    expect(await next, {'n': 2, 'keys': ['ArrowRight']});
    s
      ..press('ArrowUp')
      ..press('m');
    expect(await keys(2), {'n': 4, 'keys': ['ArrowUp', 'm']});
  });

  testWidgets('one tap casts to the only TV, and the phone is the remote', (tester) async {
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('catch_log/review'), (_) async => null);
    late FakeTv tv;
    late ReviewServer s;
    await tester.runAsync(() async {
      tv = await FakeTv.start();
      s = await ReviewServer.start(page: () => '', photo: (_) async => null, script: (_) async => Uint8List(0), port: 0);
    });
    var tvs = <CastDevice>[];
    Future<void> settle(Finder f) async {
      for (var i = 0; i < 100 && !tester.any(f); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(f, findsOneWidget);
    }

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CastPanel(
          serve: () async => s,
          sharing: () => false,
          find: () async => tvs,
          address: () async => '192.168.1.5',
          connect: tv.connect,
          patience: const Duration(seconds: 2),
        ),
      ),
    ));
    await tester.tap(find.text('Cast to the TV'));
    await settle(find.text('Mirror the phone instead')); // none found

    tvs = [tv.device, const CastDevice('Bedroom', '127.0.0.1', 1)];
    await tester.tap(find.text('Try again'));
    await settle(find.text('Bedroom'));
    await tester.runAsync(() async {
      await tester.tap(find.text('Lounge'));
      expect(await tv.opened.future, s.tvUrlOn('192.168.1.5'));
      expect(s.shared, isTrue);
      final r = await (await HttpClient().getUrl(Uri.parse('${s.localUrl}keys'))).close(); // the page is up
      await r.drain<void>();
    });
    await settle(find.textContaining('Playing on Lounge'));
    await tester.tap(find.byTooltip('Next screen'));
    await tester.runAsync(() async {
      final r = await (await HttpClient().getUrl(Uri.parse('${s.localUrl}keys?after=0'))).close();
      expect(await utf8.decodeStream(r), '{"n":1,"keys":["ArrowRight"]}');
    });
    await tester.tap(find.text('Stop'));
    await settle(find.text('Cast to the TV'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    expect(tv.running, isFalse);
    expect(s.shared, isFalse);
    await tester.runAsync(() async {
      await tv.close();
      await s.close();
    });
  });
}
