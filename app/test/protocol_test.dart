import 'dart:convert';
import 'dart:typed_data';

import 'package:catch_log/ble/protocol.dart';
import 'package:catch_log/core/crc32.dart';
import 'package:catch_log/sync/logger_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_logger.dart';

void main() {
  group('CRC-32', () {
    test('matches the protocol doc example', () {
      expect(Crc32.of(ascii.encode('The quick brown fox jumps over the lazy dog')), 0x414fa339);
    });
    test('empty input and the standard check value', () {
      expect(Crc32.of(const []), 0);
      expect(Crc32.of(ascii.encode('123456789')), 0xCBF43926);
    });
    test('update in pieces equals one pass', () {
      final data = List<int>.generate(10000, (i) => (i * 31) & 0xFF);
      final whole = Crc32.of(data);
      final pieces = Crc32.update(Crc32.update(0, data.sublist(0, 4321)), data.sublist(4321));
      expect(pieces, whole);
    });
  });

  group('codec', () {
    test('SET_HOME and HOME round the position to 1e-7 degrees', () {
      final b = encodeSetHome(-33.8568, 151.2153, 500);
      expect(b.length, 11);
      expect(b[0], Cmd.setHome);
      final d = ByteData.sublistView(b);
      expect(d.getInt32(1, Endian.little), -338568000);
      expect(d.getInt32(5, Endian.little), 1512153000);
      expect(d.getUint16(9, Endian.little), 500);
      expect(encodeSetHome(1, 2, 3, clear: true).sublist(1), List.filled(10, 0));

      final e = Uint8List(13);
      final ed = ByteData.sublistView(e);
      e[0] = Evt.home;
      e[1] = 1;
      ed.setInt32(2, -338568000, Endian.little);
      ed.setInt32(6, 1512153000, Endian.little);
      ed.setUint16(10, 500, Endian.little);
      e[12] = 1;
      final h = decodeEvent(e) as HomeEvent;
      expect(h.set, isTrue);
      expect(h.lat, closeTo(-33.8568, 1e-9));
      expect(h.lng, closeTo(151.2153, 1e-9));
      expect(h.radiusM, 500);
      expect(h.where, HomeWhere.away);
    });
    test('HELLO carries the 16-byte phone id', () {
      final id = Uint8List.fromList(List.generate(16, (i) => i + 1));
      expect(encodeHello(id), [0x01, ...id]);
      expect(() => encodeHello(Uint8List(4)), throwsArgumentError);
    });
    test('ACK is stream, day, end, CRC, little-endian', () {
      expect(encodeAck(LogStream.track, 20261130, 51234, 0x1c291ca3),
          [0x12, 0, 0x0A, 0x29, 0x35, 0x01, 0x22, 0xC8, 0, 0, 0xa3, 0x1c, 0x29, 0x1c]);
    });
    test('FETCH takes a stream mask', () {
      expect(encodeFetch({LogStream.track, LogStream.power}, 0, 20261130),
          [0x13, 0x05, 0, 0, 0, 0, 0x0A, 0x29, 0x35, 0x01]);
    });
    test('SET_PERSON matches the doc example', () {
      expect(encodeSetPerson(0, 2, 0, 1, 'Jase'), [0x15, 0, 2, 0, 1, 0, ...ascii.encode('Jase')]);
      expect(encodeSetPerson(1, 2, 2, 7, 'Sam'), [0x15, 1, 2, 2, 7, 0, ...ascii.encode('Sam')]);
    });
    test('decodes HELLO, STREAM, SEGMENT, SEGMENT_END, PERSON, ERROR', () {
      final hello = decodeEvent(Uint8List.fromList([0x81, 5, 239, 0, 42, 0, 0, 0, 1])) as HelloEvent;
      expect((hello.version, hello.chunk, hello.boot, hello.clockSet), (5, 239, 42, true));
      final st = decodeEvent(Uint8List.fromList(
              [0x8A, 1, 0x0A, 0x29, 0x35, 0x01, 0x0B, 0x29, 0x35, 0x01, 3, 0, 0x2C, 0x03, 0, 0, 0x10, 0, 0, 0]))
          as StreamEvent;
      expect((st.stream, st.firstDay, st.lastDay, st.segments, st.total, st.unsynced),
          (LogStream.events, 20261130, 20261131, 3, 812, 16));
      final seg = decodeEvent(Uint8List.fromList([0x8C, 0, 0x0A, 0x29, 0x35, 0x01, 0, 0, 0, 0, 0x22, 0xC8, 0, 0]))
          as SegmentEvent;
      expect((seg.stream, seg.day, seg.offset, seg.length), (LogStream.track, 20261130, 0, 51234));
      final end = decodeEvent(
              Uint8List.fromList([0x8D, 0, 0x0A, 0x29, 0x35, 0x01, 0x22, 0xC8, 0, 0, 0xa3, 0x1c, 0x29, 0x1c]))
          as SegmentEndEvent;
      expect((end.end, end.crc), (51234, 0x1c291ca3));
      final person = decodeEvent(Uint8List.fromList([0x93, 0, 2, 2, 0, 3, 0, 1, 0, ...ascii.encode('Jase')]))
          as PersonEvent;
      expect((person.index, person.count, person.catches, person.personId, person.name), (0, 2, 3, 1, 'Jase'));
      final err = decodeEvent(Uint8List.fromList([0xEE, 7, ...ascii.encode('crc')])) as ErrorEvent;
      expect(err.code, 7);
    });
    test('short messages throw', () {
      expect(() => decodeEvent(Uint8List.fromList([0x8D, 1, 2])), throwsA(isA<ProtocolException>()));
      expect(() => decodeEvent(Uint8List(0)), throwsA(isA<ProtocolException>()));
    });
    test('day numbers', () {
      expect(dayNumber(DateTime.utc(2026, 11, 30, 23)), 20261130);
      expect(dayDate(20261130), DateTime.utc(2026, 11, 30));
      expect(dayDate(0), isNull);
    });
    test('angler names', () {
      expect(validAnglerName('Jase'), isTrue);
      expect(validAnglerName("O'Brien-Sm."), isTrue);
      expect(validAnglerName(' Jase'), isFalse);
      expect(validAnglerName('Thirteen chrs'), isFalse);
      expect(validAnglerName('Zoë'), isFalse);
      expect(validAnglerName(''), isFalse);
    });
  });

  group('session against a fake logger', () {
    final phone = Uint8List.fromList(List.generate(16, (i) => 0xA0 + i));

    FakeLogger withDay({int maxPiece = 64 * 1024}) {
      final l = FakeLogger(maxPiece: maxPiece);
      l.addRows(LogStream.track, 20261130, [
        for (var i = 0; i < 400; i++)
          '2026-11-30T01:${(i ~/ 60).toString().padLeft(2, '0')}:${(i % 60).toString().padLeft(2, '0')}Z,'
              '-33.86${i.toString().padLeft(4, '0')},151.209900,12.34,5.20,123.45,1.2,9,14,1,A',
      ]);
      l.addRows(LogStream.events, 0, [',42,489,boot,,,,,,,fw a0e22d2 reset 1 mode logging']);
      return l;
    }

    test('hello, status, pieces in order, ack moves on, then SYNC_DONE', () async {
      final logger = withDay();
      final s = LoggerSession(logger);
      final h = await s.hello(phone);
      expect((h.version, h.boot), (5, 42));
      final st = await s.status();
      expect(st.map((e) => e.stream), LogStream.values);
      final track = st.firstWhere((e) => e.stream == LogStream.track);
      expect(track.unsynced, logger.segments[(LogStream.track, 20261130)]!.length);

      final first = await s.syncPiece();
      expect((first!.stream, first.day), (LogStream.events, 0)); // undated first
      await s.ack(first);
      final second = await s.syncPiece();
      expect((second!.stream, second.day, second.offset), (LogStream.track, 20261130, 0));
      expect(second.bytes, logger.segments[(LogStream.track, 20261130)]);
      await s.ack(second);
      expect(await s.syncPiece(), isNull);
      expect((await s.status()).every((e) => e.unsynced == 0), isTrue);
      s.dispose();
    });

    test('an unacknowledged piece comes again', () async {
      final logger = withDay();
      final s = LoggerSession(logger);
      await s.hello(phone);
      final a = await s.syncPiece();
      final b = await s.syncPiece();
      expect((b!.stream, b.day, b.offset), (a!.stream, a.day, a.offset));
      s.dispose();
    });

    test('a long segment comes in several pieces', () async {
      final logger = withDay(maxPiece: 4000);
      final s = LoggerSession(logger);
      await s.hello(phone);
      await s.ack((await s.syncPiece())!); // events
      final got = <int>[];
      var pieces = 0;
      while (true) {
        final p = await s.syncPiece();
        if (p == null) break;
        expect(p.offset, got.length);
        got.addAll(p.bytes);
        pieces++;
        await s.ack(p);
      }
      expect(got, logger.segments[(LogStream.track, 20261130)]);
      expect(pieces, greaterThan(5));
      s.dispose();
    });

    test('a corrupted byte fails the CRC and nothing is acknowledged', () async {
      final logger = withDay()..corruptByteAt = 30;
      final s = LoggerSession(logger);
      await s.hello(phone);
      await expectLater(s.syncPiece(), throwsA(isA<TransferException>()));
      expect(logger.sent, contains(Cmd.abort));
      final again = await s.syncPiece(); // the same piece, intact this time
      expect(again!.offset, 0);
      s.dispose();
    });

    test('a dropped chunk is caught', () async {
      final logger = withDay()..dropChunkAt = 0;
      final s = LoggerSession(logger);
      await s.hello(phone);
      await expectLater(s.syncPiece(), throwsA(isA<TransferException>()));
      s.dispose();
    });

    test('an older logger is refused with a clear message', () async {
      final s = LoggerSession(FakeLogger(version: 4));
      await expectLater(
          s.hello(phone), throwsA(isA<TransferException>().having((e) => e.message, 'message', contains('too old'))));
      s.dispose();
    });

    test('anglers: read, and set with new people given ids', () async {
      final logger = FakeLogger();
      final s = LoggerSession(logger);
      await s.hello(phone);
      final now = await s.anglers();
      expect(now.map((p) => (p.personId, p.name)), [(1, 'Jase'), (2, 'Matt')]);
      final set = await s.setAnglers([(1, 'Jase', 0), (0, 'Sam', 2)]);
      expect(set.map((p) => (p.personId, p.name, p.colour)), [(1, 'Jase', 0), (3, 'Sam', 2)]);
      await expectLater(s.setAnglers([(0, 'Sam', 0), (0, 'sam', 1)]),
          throwsA(isA<TransferException>().having((e) => e.loggerError, 'code', 11)));
      s.dispose();
    });

    test('FETCH makes the logger send a day again', () async {
      final logger = withDay();
      final s = LoggerSession(logger);
      await s.hello(phone);
      while (true) {
        final p = await s.syncPiece();
        if (p == null) break;
        await s.ack(p);
      }
      expect(await s.fetch({LogStream.track}, 20261130, 20261130), 1);
      final p = await s.syncPiece();
      expect((p!.stream, p.offset), (LogStream.track, 0));
      s.dispose();
    });

    test('a disconnect fails what is waiting', () async {
      final logger = withDay()..disconnectAfterBytes = 1000;
      final s = LoggerSession(logger);
      await s.hello(phone);
      await s.ack((await s.syncPiece())!);
      await expectLater(s.syncPiece(), throwsA(isA<TransferException>()));
      s.dispose();
    });
  });
}
