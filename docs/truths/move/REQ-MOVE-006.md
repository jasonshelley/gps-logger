---
id: REQ-MOVE-006
version: 2
status: draft
owner: Jason (project owner)
units: [firmware move_meter, app move_meter, reference metrics.py]
verified: behavioural test
links:
  depends_on: [REQ-MOVE-003, REQ-MOVE-005]
  source: docs/metrics.md#time-on-the-water
---

# REQ-MOVE-006 v2: Time on the water runs from first move to last in each segment

Time on the water is the sum, over segments, of the time from when the
segment's first move left the anchor's circle to the point that completed its
last move.

**Rationale:** Time stopped between moves (the boat doesn't anchor, but it
sits still while fishing) is fishing time and counts. Time
before the first move (waiting at the ramp) and after the last one (on the
desk) doesn't.

| Case | Time on the water |
|---|---|
| One move: out at 10 s, confirmed at 40 s (REQ-MOVE-003 first table) | 30 s |
| Two segments with one move each, each out 60 s before it's confirmed (REQ-MOVE-005 first table) | 120 s |
| 5 min at 5 km/h, an hour stopped, 5 min at 5 km/h, a point every 5 s moving and 60 s still | 4000 to 4200 s (the hour is in) |
| A segment with no move | 0 s |

**Always:** time on the water is no longer than the total time from the first
to the last counted point.

**Never:** time before a segment's first move counts.
**Never:** time after a segment's last move counts.

**Accepted limits:** a move is counted 30 s after it starts, so time on the
water runs a little short (about 3 minutes over 3 hours on the moving fixture).

**Changes:** v2 (2026-12-16) follows REQ-MOVE-002 v2, the 5 m threshold.
