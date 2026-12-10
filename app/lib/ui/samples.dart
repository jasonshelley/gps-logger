import 'package:flutter/services.dart';

import '../core/crc32.dart';
import '../data/repository.dart';

/// The built-in sample trip (a made-up 4-hour session at Bemm River with 20
/// catches over nine drifts, tools/make_bemm_sample.py), for trying the app before the logger
/// has had a GPS fix. It's moved back 52 weeks so it can't clash with
/// real logs, and "Remove sample trips" deletes only it.
Future<int> loadSampleTrips(Repository repo) async {
  const names = ['bemm_river.csv'];
  var trips = 0;
  for (final n in names) {
    final data = await rootBundle.load('assets/samples/$n');
    final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    final r = await repo.importLog('${Repository.samplePrefix}$n', bytes, Crc32.of(bytes),
        shift: const Duration(days: -364));
    trips += r.tripIds.length;
  }
  return trips;
}
