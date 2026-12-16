---
id: REQ-MOVE-005
version: 1
status: draft
owner: Jason (project owner)
units: [firmware move_meter, app move_meter, reference metrics.py]
verified: behavioural test
links:
  depends_on: [REQ-MOVE-003, REQ-MOVE-004]
  source: docs/metrics.md#the-rule
---

# REQ-MOVE-005 v1: A gap over 15 minutes starts a new segment

A counted point more than 900 s after the last counted point, or earlier than
it, starts a new segment: it becomes the reference point and adds no distance.

**Rationale:** A gap means the logger was off, in Transfer mode or without a
fix. The straight line across the gap isn't a measured move, and the time
across it isn't time on the water.

All points HDOP 1.0:

| Point time | Metres north | Distance added | Total distance | Notes |
|---|---|---|---|---|
| 0 s | 0 | 0 | 0 | first point: reference point |
| 60 s | 100 | 0 | 0 | out since 60 s |
| 120 s | 200 | 200 m | 200 m | a move |
| 1080 s | 1200 | 0 | 200 m | 16 min gap: new reference point, the 1 km jump isn't added |
| 1140 s | 1300 | 0 | 200 m | out since 1140 s |
| 1200 s | 1400 | 200 m | 400 m | a move |

Going back in time:

| Point time | Metres north | Distance added |
|---|---|---|
| 600 s | 0 | 0 |
| 0 s | 500 | 0 (earlier than the last point: new reference point) |

**Never:** a segment's first point adds distance.

**Never:** the time between two segments counts as time on the water.
