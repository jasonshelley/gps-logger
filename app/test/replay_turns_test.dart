import 'package:catch_log/core/replay_turns.dart';
import 'package:flutter_test/flutter_test.dart';

class _Show implements ReplayShow {
  _Show(this.cuts);
  final List<int> cuts;
  int t = 0, view = 0, loading = 0;
  final log = <String>[];
  Set<int> missing = {};
  @override
  bool starting = false;
  @override
  bool get cutDue => view < cuts.length && cuts[view] <= t;
  @override
  bool cut() {
    if (loading > 0) return false;
    log.add('cut');
    view++;
    return true;
  }

  @override
  bool? photo(int? i) {
    if (missing.contains(i)) return null;
    log.add(i == null ? 'away' : 'photo $i');
    return true;
  }
}

/// Plays to 60 s at 1x, and says what happened with how long the boat stood
/// still. The first picture takes [loading] ms to load.
List<String> _play(List<int> photos, List<int> cuts, {Set<int> missing = const {}, int loading = 0}) {
  final turns = ReplayTurns(ReplayTurns.plan(photos, cuts, (_) => 1, end: 60000));
  final show = _Show(cuts)
    ..missing = missing
    ..loading = loading;
  var still = 0;
  for (var ms = 0; show.t < 60000; ms += 10) {
    expect(ms, lessThan(200000), reason: 'stuck');
    if (show.cutDue && show.loading > 0) show.loading -= 10;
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
  test('the boat never waits for a cut, and stands still before and after a photo', () {
    expect(_play([10000], [30000]), ['photo 0', 'away', 'still 4.3 at 10.0', 'cut']);
  });
  test('a photo just after a cut gives time to see where they are', () {
    expect(_play([29000], [30000]), ['photo 0', 'away', 'still 4.3 at 29.0', 'cut']);
    expect(_play([30000], [30000]), ['cut', 'photo 0', 'away', 'still 4.3 at 31.5']);
    expect(_play([31000], [30000]), ['cut', 'photo 0', 'away', 'still 4.3 at 31.5']);
    expect(_play([32000], [30000]), ['cut', 'photo 0', 'away', 'still 4.3 at 32.0']);
    // but never past the end, where it would never come up
    expect(ReplayTurns.plan([59900], [59500], (_) => 1, end: 60000).single.at, 60000);
  });
  test('only a picture that has not loaded holds the boat', () {
    expect(_play([], [30000], loading: 800), ['cut', 'still 0.8 at 30.0']);
  });
  test('photos together are one stop', () {
    expect(_play([10000, 10900], []), ['photo 0', 'photo 1', 'away', 'still 7.5 at 10.0']);
  });
  test('the boat waits for a late photo, but not for ever', () {
    expect(_play([10000], [], missing: {0}), ['still 2.9 at 10.0']);
  });
  test('paused at a stop, it goes on with what is left there', () {
    final turns = ReplayTurns(ReplayTurns.plan([10000, 40000], const [], (_) => 1, end: 60000));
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
