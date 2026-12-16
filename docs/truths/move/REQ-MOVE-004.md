---
id: REQ-MOVE-004
version: 1
status: draft
owner: Jason (project owner)
units: [firmware move_meter, app move_meter, reference metrics.py]
verified: behavioural test
links:
  source: docs/metrics.md#the-rule
---

# REQ-MOVE-004 v1: Points with HDOP over 5 are ignored

A track point with HDOP over 5, or with no HDOP, is ignored completely by the
movement rule.

**Rationale:** Above HDOP 5 the threshold would be over 625 m and the position
is too poor to trust. "Completely" means such points don't add distance, don't
move the reference point and don't keep a segment alive.

Starting from a counted point at 0 s, 0 m:

| Point time | Metres north | HDOP | Distance added | Notes |
|---|---|---|---|---|
| 10 s | 500 | 5.1 | 0 | ignored |
| 60 s | 500 | 9.9 | 0 | ignored |
| 1200 s | 500 | 1.0 | 0 | 20 min since the last counted point: new segment |
| 1260 s | 500 | 1.0 | 0 | same place as the new reference point |

**Never:** a point with HDOP over 5 changes the distance, the time on the
water, the reference point or the time of the last counted point.

**Never:** a point with no HDOP changes the distance.
