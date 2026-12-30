import 'package:catch_log/core/replay_turns.dart';
import 'package:flutter_test/flutter_test.dart';

class _Show implements ReplayShow {
  _Show(this.zooms);
  final List<int> zooms;
  int t = 0, view = 0, zoomFor = 0;
  final log = <String>[];
  Set<int> missing = {};
  @override
  bool get zooming => zoomFor > 0;
  @override
  bool get zoomDue => !zooming && view < zooms.length && zooms[view] <= t;
  @override
  void zoom() {
    log.add('zoom');
    view++;
    zoomFor = 1200;
  }

  @override
  bool? photo(int? i) {
    if (missing.contains(i)) return null;
    log.add(i == null ? 'away' : 'photo $i');
    return true;
  }
}

/// Plays to 60 s at 1x, and says what happened with how long the boat stood still.
List<String> _play(List<int> photos, List<int> zooms, {Set<int> missing = const {}}) {
  final turns = ReplayTurns(ReplayTurns.plan(photos, zooms, (_) => 1)), show = _Show(zooms)..missing = missing;
  var still = 0;
  for (var ms = 0; show.t < 60000; ms += 10) {
    expect(ms, lessThan(200000), reason: 'stuck');
    if (show.zoomFor > 0) show.zoomFor -= 10;
    if (turns.step(Duration(milliseconds: ms), show.t, show)) {
      if (still > 0) show.log.add('still ${(still / 100).round() / 10} at ${show.t / 1000}');
      still = 0;
      show.t += 10;
    } else {
      still += 10;
    }
  }
  return show.log;
}

void main() {
  test('a zoom and a photo each have the boat still before and after', () {
    expect(_play([10000], [30000]),
        ['photo 0', 'away', 'still 4.3 at 10.0', 'zoom', 'still 2.3 at 30.0']);
  });
  test('a photo close to a zoom shares its stop, in the order they happened', () {
    expect(_play([29000], [30000]), ['photo 0', 'away', 'zoom', 'still 6.2 at 30.0']);
    expect(_play([31000], [30000]), ['zoom', 'photo 0', 'away', 'still 6.2 at 30.0']);
    expect(_play([32000], [30000]), hasLength(5), reason: 'too far apart');
  });
  test('photos together are one stop', () {
    expect(_play([10000, 10900], []), ['photo 0', 'photo 1', 'away', 'still 7.5 at 10.0']);
  });
  test('the boat waits for a late photo, but not for ever', () {
    expect(_play([10000], [], missing: {0}), ['still 2.9 at 10.0']);
  });
  test('paused at a stop, it goes on with what is left there', () {
    final turns = ReplayTurns(ReplayTurns.plan([10000, 40000], const [], (_) => 1));
    turns.seek(0);
    turns.at = 10000;
    turns.seek(10000);
    expect(turns.next, 0);
    turns.seek(20000);
    expect(turns.next, 1);
    turns.seek(null);
    expect(turns.next, 0);
  });
}
