import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:catch_log/core/place_time.dart';

/// Every test has the time zone map, as the app does from its start.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  loadZoneMap(ByteData.sublistView(File(zoneMapAsset).readAsBytesSync()));
  await testMain();
}
