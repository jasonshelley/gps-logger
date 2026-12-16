# Trace: truths to tests

> Draft for the R2 pilot. The tests haven't been changed yet: this table is
> worked out by reading them. Once agreed, each test will name the truth it
> verifies, and this file can be generated.

Test names:
- **C:** `test/test_metrics/test_main.cpp` (firmware, `pio test -e native`)
- **D:** `app/test/metrics_test.dart` or `app/test/meter_test.dart` (app, `flutter test`)

## Movement rule

| Truth | Row or line | Firmware (C++) | App (Dart) |
|---|---|---|---|
| REQ-MOVE-001 | (-37,158) to (-36,158) | C: test_distance_formula | – |
| | (-33,151) to (-34,151) | – | D: the distance formula is the logger's atan2 form |
| | same point | C: test_distance_formula | D: the distance formula ... |
| | Always: A to B equals B to A | **none** | **none** |
| | Never: negative | **none** | **none** |
| REQ-MOVE-002 | HDOP 0.5, 1.0, 2.0, 3.5, 5.0 | C: test_threshold_grows_with_hdop | – |
| | HDOP 0.7, 2.2 | – | D: the distance formula ... |
| | HDOP 1.3 | **none** | **none** |
| | Always: at least 5 m; grows with HDOP | **none** | **none** |
| REQ-MOVE-003 | 30 s out table | C: test_move_needs_30_s_outside | **none** |
| | moving at 5 km/h table | C: test_once_moving_each_point_counts | **none** |
| | back inside table | C: test_coming_back_inside_cancels | **none** |
| | Always / Never lines | partly, through the tables | **none** |
| REQ-MOVE-004 | HDOP over 5 table | C: test_points_over_hdop_5_are_ignored | **none** |
| | Never: no HDOP changes distance | – (the caller skips empty HDOP before the meter) | **none** |
| REQ-MOVE-005 | gap table | C: test_gap_starts_a_new_segment | **none** |
| | back in time table | C: test_going_back_in_time_starts_a_new_segment | **none** |
| REQ-MOVE-006 | one move: 30 s | C: test_move_needs_30_s_outside | **none** |
| | two segments: 120 s | C: test_gap_starts_a_new_segment | **none** |
| | hour stopped: 4000 to 4200 s | C: test_time_stopped_between_moves_counts | **none** |
| | no move: 0 s | C: test_jitter_inside_threshold_adds_nothing | **none** |
| | Always / Never lines | **none** | **none** |
| REQ-MOVE-007 | desk log | C: test_desk_log_is_stationary | covered by REQ-MOVE-009's exact 0 |
| | synthetic jitter | C: test_jitter_inside_threshold_adds_nothing | **none** |
| REQ-MOVE-008 | moving-noisy, within 5% / 300 s | C: test_moving_track_is_within_5_percent | covered by REQ-MOVE-009's exact numbers |
| | drift 1 km/h | C: test_slow_drift_counts | **none** |
| | motor, stop, motor | C: test_time_stopped_between_moves_counts | **none** |
| REQ-MOVE-009 | desk, moving-noisy | C: the exact asserts in the two fixture tests | D: the shared fixtures (3 tests) |
| | gps20261108.csv, and from a reset time | **none** | D: meter_test.dart (two tests) |
| | moving-noisy from a reset time (3 rows) | n/a: the logger's trip has no reset | D: a reset part way through a trip |

## Tests with no truth in this slice

| Test | Where it belongs |
|---|---|
| C: test_clear_starts_again | The logger's trip (starts at power-on). Next slice, or retire the test |
| D: the totals add up both files; trip list thumbnails | App trips and totals: no truths yet |
| D: the map group (stationary draws as a dot, moving draws close to 6831 m, poor fixes left off) | App map: uses the movement rule but has no truths yet |
| D: meter_test.dart reset tests | App trip meter: no truths yet |

## Gaps found

1. **The app tests only the fixtures.** None of the rule's detailed cases
   (REQ-MOVE-003 to 006) is tested in Dart. The fixtures agree today, but a
   Dart-only bug in an edge case (back in time, a gap, an excursion that comes
   back) wouldn't be caught.
2. **No Always/Never line has a property test** in either language.
3. **Boundaries aren't tested:** a point exactly on the threshold (counts as
   outside). HDOP exactly 5.0 is now tested in C++ only.
4. **Expected numbers are copied by hand** into the C++ and Dart tests from
   `tools/metrics.py`. If REQ-MOVE-009's table were a CSV in `test-data/` that
   both test suites read, the truth's table would be the test data.
5. **Tests mix two kinds of truth.** `test_desk_log_is_stationary` and
   `test_moving_track_is_within_5_percent` assert both the real-world
   tolerance (REQ-MOVE-007/008) and the exact reference numbers
   (REQ-MOVE-009). Split, each failure would point at one truth.
6. **Docs have drifted.** `docs/metrics.md` "Where the logger uses it" still
   describes the old trip meter (`METER` event, `/trip.txt`, rebuild at boot),
   which B21 removed. "Changing the rule" names two places to change, but the
   Dart port is a third.
