---
id: REQ-MOVE-001
version: 1
status: draft
owner: Jason (project owner)
units: [firmware move_meter, app move_meter, reference metrics.py]
verified: behavioural test
links:
  source: docs/metrics.md#distance-formula
---

# REQ-MOVE-001 v1: Distance between two points is great-circle on a fixed sphere

The distance between two positions is the great-circle distance on a sphere of
radius 6 371 009 m, in double precision.

**Rationale:** It's the formula TinyGPSPlusPlus uses on the logger. Every
implementation must use the same one, or REQ-MOVE-009 can't hold.

| From | To | Distance |
|---|---|---|
| -37.0, 158.0 | -36.0, 158.0 | 111 195.08 m (± 0.01) |
| -33.0, 151.0 | -34.0, 151.0 | 111 195.08 m (± 0.01) |
| -37.0, 158.0 | -37.0, 158.0 | 0 m |

**Always:** the distance from A to B is within 1 mm of the distance from B to A.

**Never:** the distance is negative.
