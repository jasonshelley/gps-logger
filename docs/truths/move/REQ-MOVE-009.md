---
id: REQ-MOVE-009
version: 1
status: draft
owner: Jason (project owner)
units: [firmware move_meter, app move_meter, reference metrics.py]
verified: integration test (same fixtures through every implementation)
links:
  depends_on: [REQ-MOVE-001, REQ-MOVE-002, REQ-MOVE-003, REQ-MOVE-004, REQ-MOVE-005, REQ-MOVE-006]
  source: docs/metrics.md#inputs
---

# REQ-MOVE-009 v1: The logger and the app give identical numbers

For the same track rows, the firmware, the app and the reference implementation
give the same distance to the metre and the same time on the water to the
second.

**Rationale:** The logger's screen and the app's trip both show distance and
time on the water. If they disagree, neither is trusted. This is an agreement
truth, so it's exact; how close the numbers are to the real world is
REQ-MOVE-007 and REQ-MOVE-008.

| Track | Distance | Time on the water |
|---|---|---|
| `test-data/stationary-desk.csv` | 0 m | 0 s |
| `test-data/moving-noisy.csv` | 6667 m | 11 205 s |
| `app/test/fixtures/gps20261108.csv` | 8406 m | 8555 s |
| `test-data/moving-noisy.csv` from 2026-11-08T21:00Z | 4199 m | 5744 s |
| `test-data/moving-noisy.csv` from 2026-11-08T22:30Z | 3231 m | 2238 s |
| `test-data/moving-noisy.csv` from 2026-11-08T23:00Z | 797 m | 514 s |

**Always:** every implementation's distance, rounded to the metre, equals the
reference's.

**Always:** every implementation's time on the water equals the reference's.

**Accepted limits:** a point almost exactly on a threshold could in theory fall
on different sides in different languages. None of the fixtures does.
