---
id: REQ-MOVE-009
version: 2
status: draft
owner: Jason (project owner)
units: [firmware move_meter, app move_meter, reference metrics.py]
verified: integration test (same fixtures through every implementation)
links:
  depends_on: [REQ-MOVE-001, REQ-MOVE-002, REQ-MOVE-003, REQ-MOVE-004, REQ-MOVE-005, REQ-MOVE-006]
  source: docs/metrics.md#inputs
---

# REQ-MOVE-009 v2: The logger and the app give identical numbers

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
| `test-data/moving-noisy.csv` | 6860 m | 11 308 s |
| `app/test/fixtures/gps20261108.csv` | 8507 m | 11 395 s |
| `app/test/fixtures/gps20261108.csv` from 2026-11-07T20:00Z | 4568 m | 5865 s |
| `test-data/moving-noisy.csv` from 2026-11-08T21:00Z | 4352 m | 5898 s |
| `test-data/moving-noisy.csv` from 2026-11-08T22:30Z | 3338 m | 2344 s |
| `test-data/moving-noisy.csv` from 2026-11-08T23:00Z | 838 m | 558 s |

**Always:** every implementation's distance, rounded to the metre, equals the
reference's.

**Always:** every implementation's time on the water equals the reference's.

**Accepted limits:** a point almost exactly on a threshold could in theory fall
on different sides in different languages. None of the fixtures does.

**Changes:** v2 (2026-12-16) follows REQ-MOVE-002 v2, the 5 m threshold, and the
regenerated moving fixture (noise up to ± 3 m), and REQ-MOVE-003 v3.
