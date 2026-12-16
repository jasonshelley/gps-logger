---
id: REQ-MOVE-002
version: 2
status: draft
owner: Jason (project owner)
units: [firmware move_meter, app move_meter, reference metrics.py]
verified: behavioural test
links:
  source: docs/metrics.md#constants
---

# REQ-MOVE-002 v2: The movement threshold grows steeply with HDOP

A point's movement threshold is max(5 m, 5 m × its HDOP³).

**Rationale:** GPS error grows with HDOP. On the desk log (HDOP 2.2 to 5.0) the
position wandered up to 100 m while still; on the water HDOP is usually near 1.
A fixed threshold needed 80 m to ignore the desk wander, which would cut real
moves on the water. On the water, 5 m is plenty (Jason, 2026-12-16), so the
curve is steep: small at a good HDOP, large at a poor one.

| HDOP | Threshold |
|---|---|
| 0.5 | 5 m |
| 0.7 | 5 m |
| 1.0 | 5 m |
| 1.3 | 10.985 m |
| 2.0 | 40 m |
| 2.2 | 53.24 m |
| 3.5 | 214.375 m |
| 5.0 | 625 m |

**Always:** the threshold is at least 5 m.

**Always:** a higher HDOP gives a threshold at least as large as a lower HDOP.

**Accepted limits:** position wander of more than about ±5 m at HDOP 1 that lasts
30 s counts as movement. The boat doesn't anchor, so swinging on a rope isn't a
concern, but there's no real log of the boat sitting still at HDOP 1 to check
this against yet.

**Changes:** v2 (2026-12-16): was max(25 m, 30 m × HDOP).
