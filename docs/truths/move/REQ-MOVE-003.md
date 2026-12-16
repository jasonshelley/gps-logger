---
id: REQ-MOVE-003
version: 2
status: draft
owner: Jason (project owner)
units: [firmware move_meter, app move_meter, reference metrics.py]
verified: behavioural test
links:
  depends_on: [REQ-MOVE-001, REQ-MOVE-002]
  source: docs/metrics.md#the-rule
---

# REQ-MOVE-003 v2: A move counts after 30 s outside the threshold

A move is counted when every counted point for at least 30 s has been at least
its threshold from the reference point; the move adds the straight-line distance from the
reference point to the point that completes it, and that point becomes the new reference point.

**Rationale:** GPS jitter makes single points jump out of any circle. Requiring
the position to stay out for 30 s separates a real move from a wander. The
points in between aren't added, so jitter along the way adds nothing.

Starting from a reference point at 0 m, all points HDOP 1.0 (threshold 5 m), moving
north:

| Point time | Metres from reference point | Outside since | Distance added |
|---|---|---|---|
| 10 s | 50 | 10 s | 0 (just left) |
| 35 s | 52 | 10 s | 0 (25 s out) |
| 40 s | 51 | 10 s | 51 m (30 s out: a move) |

An excursion that comes back inside:

| Point time | Metres from reference point | Outside since | Distance added |
|---|---|---|---|
| 10 s | 60 | 10 s | 0 |
| 20 s | 3 | none (back inside) | 0 |
| 40 s | 60 | 40 s | 0 (out again, the clock restarted) |

**Always:** the distance added by a move equals the distance from the reference point to
the point that completes it.

**Never:** a move is counted while any point in the 30 s was inside the
threshold.
**Never:** a point inside the threshold adds distance.

**Accepted limits:**
- When the boat stops, the last partial step (under the threshold, about 5 m
  at HDOP 1) isn't counted.
- Zigzags smaller than 50 to 80 m at 5 km/h are cut short.

**Changes:** v2 (2026-12-16) follows REQ-MOVE-002 v2, the 5 m threshold.
