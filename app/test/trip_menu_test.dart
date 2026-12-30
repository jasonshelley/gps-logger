import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:catch_log/core/crc32.dart';
import 'package:catch_log/data/database.dart';
import 'package:catch_log/data/repository.dart';
import 'package:catch_log/main.dart';
import 'package:catch_log/ui/theme.dart';
import 'package:catch_log/ui/trip_map.dart';
import 'package:catch_log/ui/trip_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A blank stand-in for the map that counts the times it's asked to move.
class _BlankMap extends MapLibrePlatform {
  static int moves = 0;
  @override
  Widget buildView(Map<String, dynamic> params, OnPlatformViewCreatedCallback created,
          Set<Factory<OneSequenceGestureRecognizer>>? gestures) =>
      _Blank(() => created(0));
  @override
  Future<void> initPlatform(int id) async {
    Future<void>.delayed(const Duration(milliseconds: 50), () => onMapStyleLoadedPlatform(null));
  }

  @override
  Future<bool?> moveCamera(CameraUpdate u) async => true;
  @override
  Future<bool?> animateCamera(CameraUpdate u, {Duration? duration}) async {
    moves++;
    return true;
  }

  @override
  Future<CameraPosition?> queryCameraPosition() async => const CameraPosition(target: LatLng(-37.7, 149), zoom: 12);
  @override
  Future<List<String>> setLayersVisibility(List<String> ids, bool visible) async => const [];
  @override
  Future<bool> setLayerFilter(String id, String f) async => true;
  @override
  dynamic noSuchMethod(Invocation i) => Future<void>.value();
}

class _Blank extends StatefulWidget {
  const _Blank(this.created);
  final VoidCallback created;
  @override
  State<_Blank> createState() => _BlankState();
}

class _BlankState extends State<_Blank> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.created());
  }

  @override
  Widget build(BuildContext context) => const ColoredBox(color: Color(0xFF3D6B73), child: SizedBox.expand());
}

const _labels = ['TV review', 'Send replay', 'Make video', 'Show all-time heat map', 'Fit route', 'Share GPX'];

/// With SHOTS set to a folder, saves what's on screen there, to look at.
Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['SHOTS'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    final image = await layer.toImage(Offset.zero & tester.view.physicalSize);
    final png = await image.toByteData(format: ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

void main() {
  sqfliteFfiInit();

  // The phone's own fonts, so the labels take the room they do there.
  setUpAll(() async {
    final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    for (final (family, files) in [
      ('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']),
      ('MaterialIcons', ['MaterialIcons-Regular.otf']),
    ]) {
      final l = FontLoader(family);
      for (final f in files) {
        l.addFont(File('$dir/$f').readAsBytes().then(ByteData.sublistView));
      }
      await l.load();
    }
    await (FontLoader('Fredoka')..addFont(rootBundle.load('assets/fonts/Fredoka.ttf'))).load();
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('every trip action is in the one menu, at font ×$scale', (tester) async {
      tester.view
        ..physicalSize = const Size(1080, 2400)
        ..devicePixelRatio = 3
        ..padding = const FakeViewPadding(top: 72);
      addTearDown(tester.view.reset);
      final old = MapLibrePlatform.createInstance;
      addTearDown(() => MapLibrePlatform.createInstance = old);
      MapLibrePlatform.createInstance = _BlankMap.new;

      final tmp = Directory.systemTemp.createTempSync('catchlog');
      final repo = (await tester.runAsync(() async {
        final repo = Repository(await openAppDatabase(factory: databaseFactoryFfi, path: '${tmp.path}/catch_log.db'),
            logDir: Directory('${tmp.path}/logs'));
        final bytes = File('test/fixtures/gps20261108.csv').readAsBytesSync();
        await repo.importLog('gps20261108.csv', bytes, Crc32.of(bytes));
        return repo;
      }))!;
      final trip = (await tester.runAsync(repo.trips))!.firstWhere((t) => t.stats.pointCount > 1);
      Future<void> settle([int n = 8]) async {
        for (var i = 0; i < n; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tester.pumpWidget(AppScope(
        services: AppServices(repo: repo, httpClient: MockClient((_) async => http.Response('', 500))),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
          home: TripScreen(tripId: trip.id),
        ),
      ));
      for (var i = 0; i < 20 && !tester.any(find.byTooltip('Menu')); i++) {
        await settle(2);
      }
      await settle();
      await _shot(tester, 'trip-closed-$scale');
      for (final l in _labels) {
        expect(find.text(l), findsNothing);
        expect(find.byTooltip(l), findsNothing);
      }

      await tester.tap(find.byTooltip('Menu'));
      await settle();
      await _shot(tester, 'trip-open-$scale');
      for (final l in _labels) {
        expect(find.text(l).hitTestable(), findsOneWidget);
      }
      final before = _BlankMap.moves;
      await tester.tap(find.text('Fit route'));
      await settle();
      expect(_BlankMap.moves, before + 1);
      expect(find.text('Fit route'), findsNothing, reason: 'the menu closes');

      await tester.tap(find.byTooltip('Menu'));
      await settle();
      await tester.tap(find.text('Show all-time heat map'));
      await settle();
      expect(tester.widget<TripMap>(find.byType(TripMap)).allTime, isNotEmpty);
      await tester.tap(find.byTooltip('Menu'));
      await settle();
      await tester.tap(find.text('Hide all-time heat map'));
      await settle();
      expect(tester.widget<TripMap>(find.byType(TripMap)).allTime, isNull);

      if (!tester.any(find.byTooltip('Replay trip').hitTestable())) {
        // large text pushes the play button off the bottom
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
        await settle();
      }
      // A playing replay has the camera, so Fit route waits.
      await tester.tap(find.byTooltip('Replay trip'));
      await settle(2);
      await tester.tap(find.byTooltip('Menu'));
      await settle(4);
      await _shot(tester, 'trip-playing-$scale');
      final fit = find.ancestor(of: find.text('Fit route'), matching: find.byWidgetPredicate((w) => w is PopupMenuItem));
      expect(tester.widget<PopupMenuItem<dynamic>>(fit).enabled, isFalse);
      // The phone's Back closes the menu, not the trip.
      await tester.binding.handlePopRoute();
      await settle();
      expect(find.text('Send replay'), findsNothing);

      // Still there with the sheet right up.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
      await settle();
      await tester.tap(find.byTooltip('Pause'));
      await settle();
      await _shot(tester, 'trip-up-$scale');
      expect(find.byTooltip('Menu').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Menu'));
      await settle();
      await tester.tap(find.text('TV review'));
      await settle();
      expect(find.widgetWithText(AppBar, 'TV review'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await settle(3);
      await tester.pump(const Duration(seconds: 30));
      await tester.runAsync(() => repo.db.close());
    });
  }
}
