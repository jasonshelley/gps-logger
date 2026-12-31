import 'dart:io';
import 'dart:ui' as ui;

import 'package:catch_log/core/crc32.dart';
import 'package:catch_log/core/fish_judging.dart';
import 'package:catch_log/data/database.dart';
import 'package:catch_log/data/repository.dart';
import 'package:catch_log/main.dart';
import 'package:catch_log/ui/fish_judging_screen.dart';
import 'package:catch_log/ui/theme.dart';
import 'package:catch_log/ui/trip_extras.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A stand-in photo, or with FISH set to a folder, that folder's photos.
Future<Uint8List> _photo(int i) async {
  final dir = Platform.environment['FISH'];
  if (dir != null) {
    final all = [for (final f in Directory(dir).listSync().whereType<File>()) f.path]..sort();
    return File(all[i % all.length]).readAsBytesSync();
  }
  final r = ui.PictureRecorder();
  Canvas(r).drawColor(Color(0xFF336699 + i * 4000), BlendMode.src);
  final png = await (await r.endRecording().toImage(60, 50)).toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['SHOTS'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    final image = await layer.toImage(Offset.zero & tester.view.physicalSize);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

void main() {
  sqfliteFfiInit();

  setUpAll(() async {
    // real fonts, so sizes are the phone's (and pictures can be read)
    Future<void> load(String family, String path) async {
      if (!File(path).existsSync()) return;
      await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())))).load();
    }

    final sdk = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    await load('Fredoka', 'assets/fonts/Fredoka.ttf');
    await load('Roboto', '$sdk/Roboto-Regular.ttf');
    await load('MaterialIcons', '$sdk/MaterialIcons-Regular.otf');
  });

  for (final scale in [1.0, 1.6]) {
    testWidgets('judging two days of a trip at font ×$scale', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final tmp = Directory.systemTemp.createTempSync('judging');
      final repo = (await tester.runAsync(() async {
        final db = await openAppDatabase(factory: databaseFactoryFfi, path: '${tmp.path}/catch_log.db');
        final r = Repository(db, logDir: Directory('${tmp.path}/logs'));
        for (final f in ['gps20261108.csv', 'gps20261110.csv']) {
          final bytes = File('test/fixtures/$f').readAsBytesSync();
          await r.importLog(f, bytes, Crc32.of(bytes));
        }
        return r;
      }))!;
      final trips = (await tester.runAsync(repo.trips))!;
      final photos = (await tester.runAsync(() async => [for (var i = 0; i < 8; i++) await _photo(i)]))!;
      var n = 0;

      Future<void> open() async {
        await tester.pumpWidget(AppScope(
          services: AppServices(repo: repo, httpClient: MockClient((_) async => http.Response('', 500))),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildTheme(Brightness.light),
            builder: (c, child) =>
                MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
            home: FishJudgingScreen(
              key: UniqueKey(),
              tripId: trips.first.id,
              now: trips.first.stats.end.add(const Duration(hours: 5)),
              shots: (d, _) async => (
                PhotoAccess.granted,
                {
                  for (final c in d.catches)
                    c.id: [
                      () {
                        final i = n++;
                        return (int px) async => photos[i % photos.length];
                      }(),
                    ],
                },
              ),
            ),
          ),
        ));
        await _settle(tester);
      }

      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(f);
        await _settle(tester);
      }

      Finder fish() => find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('fish '));

      await open();
      expect(find.text('Tap the biggest fish'), findsOneWidget);
      expect(find.text('None were big'), findsOneWidget);
      await tap(fish().at(1));
      await tap(fish().at(0));
      expect(find.text('Next biggest?'), findsOneWidget);
      await _shot(tester, 'judge-lineup-$scale');
      // tapped again, it's off, and the next moves up
      await tap(fish().at(1));
      await tap(find.text('A big one with no photo'));
      expect(find.text('Done').evaluate().length + find.text("The rest aren't big").evaluate().length, 1);
      await tap(find.byType(FilledButton));
      expect(find.text('Most fish'), findsOneWidget);
      final first = (await tester.runAsync(repo.judging))!;
      expect(first.days.single.big.length, 2);
      expect(first.days.single.big.last.caughtMs, null);

      // the other day, then the two biggest meet
      await tap(find.byType(FilledButton));
      await tap(fish().at(0));
      await tap(find.byType(FilledButton).last);
      expect(find.text('Which one was bigger?'), findsOneWidget);
      await _shot(tester, 'judge-duel-$scale');
      final duel = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('duel '));
      await tap(duel.first);
      await _shot(tester, 'judge-score-$scale');
      expect(find.text('Which one was bigger?'), findsNothing);

      // it's all still there next time
      final kept = (await tester.runAsync(repo.judging))!;
      expect(biggestOf(kept.days, kept.duels), hasLength(1));
      await open();
      expect(find.text('Biggest fish'), findsWidgets);
      expect(find.text('Tap the biggest fish'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(repo.judging);
      await tester.runAsync(() => repo.db.close());
    });
  }
}
