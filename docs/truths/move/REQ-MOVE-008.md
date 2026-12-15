---
id: REQ-MOVE-008
version: 1
status: draft
owner: Jason (project owner)
units: [firmware move_meter, app move_meter, reference metrics.py]
verified: behavioural test against synthetic fixtures with known true values
links:
  depends_on: [REQ-MOVE-003, REQ-MOVE-005, REQ-MOVE-006]
  source: docs/metrics.md#results-on-the-fixtures
---

# REQ-MOVE-008 v1: A moving boat's distance and time are close to the truth

For a boat moving at 1 km/h or more with GPS noise of ± 8 m, distance is within
5% of the true distance and time on the water within 5 minutes of the true
time.

**Rationale:** Trolling and drifting are slow. The rule must still count them,
or the trip meter only measures motoring.

| Track | True distance | True time on the water | Distance | Time on the water |
|---|---|---|---|---|
| `test-data/moving-noisy.csv` (motor, anchor 1 h, drift 1 h, motor, 20 min gap, motor) | 6831 m | 11 400 s | 6831 m ± 5% | 11 400 s ± 300 s |
| Drift at 1 km/h for an hour, a point a minute, no noise | 1000 m | 3600 s | 1000 m ± 50 m | at least 3300 s |
| 5 min at 5 km/h, an hour at anchor, 5 min at 5 km/h | 840 m | about 4100 s | 840 m ± 60 m | 4000 to 4200 s |

**Accepted limits:** see REQ-MOVE-003 and REQ-MOVE-006. On twelve noise seeds
the moving fixture gives −2.5% to −1.3% on distance.
