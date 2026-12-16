---
id: REQ-MOVE-003
version: 3
status: draft
owner: Jason (project owner)
units: [firmware move_meter, app move_meter, reference metrics.py]
verified: behavioural test
links:
  depends_on: [REQ-MOVE-001, REQ-MOVE-002]
  source: docs/metrics.md#the-rule
---

# REQ-MOVE-003 v3: Starting to move takes 30 s outside the threshold; after that every point counts

From rest, a move is counted when every counted point for at least 30 s has been
at least its threshold from the reference point. Once moving (a move counted in
the last 30 s), each point at least its threshold from the reference point is a
move straight away. A move adds the straight-line distance from the reference
point to the point, and that point becomes the new reference point.

**Rationale:** GPS jitter makes single points jump out of any circle, so
starting to move needs the position to stay out for 30 s. Once the boat is
clearly moving, waiting 30 s for every step would measure the route in 30 s
chords and lose its shape, so while moving every logged point counts.

Starting from rest at a reference point at 0 m, all points HDOP 1.0 (threshold
5 m), moving north:

| Point time | Metres from start | Outside since | Distance added | Notes |
|---|---|---|---|---|
| 10 s | 50 | 10 s | 0 | just left |
| 35 s | 52 | 10 s | 0 | 25 s out |
| 40 s | 51 | 10 s | 51 m | 30 s out: the first move |

Moving at 5 km/h, a point every 5 s:

| Point time | Metres from start | Distance added | Notes |
|---|---|---|---|
| 5 s to 30 s | 7, 14 ... 42 | 0 | from rest, out since 5 s |
| 35 s | 49 | 49 m | 30 s out: the first move |
| 40 s | 56 | 7 m | moving: counts at once |
| 45 s | 56 | 0 | inside: stopped |
| 85 s | 63 | 0 | 45 s since the last move: from rest again |

An excursion from rest that comes back inside:

| Point time | Metres from reference point | Outside since | Distance added |
|---|---|---|---|
| 10 s | 60 | 10 s | 0 |
| 20 s | 3 | none (back inside) | 0 |
| 40 s | 60 | 40 s | 0 (out again, the clock restarted) |

**Always:** the distance added by a move equals the distance from the reference
point to the point that makes the move.

**Never:** a point inside the threshold adds distance.

**Never:** a move from rest is counted while any point in its 30 s was inside
the threshold.

**Accepted limits:**
- When the boat stops, the last partial step (under the threshold, about 5 m
  at HDOP 1) isn't counted.
- While moving, GPS noise across each 5 s step adds a little: the moving
  fixture reads 0.4% over.

**Changes:** v2 (2026-12-16) followed REQ-MOVE-002 v2, the 5 m threshold.
v3 (2026-12-16): the 30 s wait now applies only when starting from rest;
previously every move waited 30 s, which cut the route into 30 s chords.
