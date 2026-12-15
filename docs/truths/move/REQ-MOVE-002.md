---
id: REQ-MOVE-002
version: 1
status: draft
owner: Jason (project owner)
units: [firmware move_meter, app move_meter, reference metrics.py]
verified: behavioural test
links:
  source: docs/metrics.md#constants
---

# REQ-MOVE-002 v1: The movement threshold grows with HDOP

A point's movement threshold is max(25 m, 30 m × its HDOP).

**Rationale:** GPS error grows with HDOP. On the desk log (HDOP 2.2 to 5.0) the
position wandered up to 100 m while still; on the water HDOP is usually near 1.
A fixed threshold needed 80 m to ignore the desk wander, which would cut real
moves on the water.

| HDOP | Threshold |
|---|---|
| 0.5 | 25 m |
| 0.7 | 25 m |
| 1.0 | 30 m |
| 2.2 | 66 m |
| 3.5 | 105 m |
| 5.0 | 150 m |

**Always:** the threshold is at least 25 m.

**Always:** a higher HDOP gives a threshold at least as large as a lower HDOP.
