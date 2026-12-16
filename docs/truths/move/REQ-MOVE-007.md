---
id: REQ-MOVE-007
version: 2
status: draft
owner: Jason (project owner)
units: [firmware move_meter, app move_meter, reference metrics.py]
verified: behavioural test against recorded fixtures
links:
  depends_on: [REQ-MOVE-002, REQ-MOVE-003]
  source: docs/metrics.md#why
---

# REQ-MOVE-007 v2: A logger sitting still adds no distance or time

A logger that isn't moving shows under 50 m and at most 60 s on the water,
however much its GPS position wanders.

**Rationale:** The first trip meter showed 3.2 km and 1 h 05 min on the water
for a logger left on a desk, which made the numbers meaningless. This is the
outcome the rule exists for.

| Track | What it is | Distance | Time on the water |
|---|---|---|---|
| `test-data/stationary-desk.csv` | Real desk log, 313 points over 1.6 h indoors, HDOP 2.2 to 5.0 | under 50 m | at most 60 s |
| 600 points every 5 s, jittering up to 5 m each way around one spot, HDOP 1.0 | Synthetic jitter at the threshold | 0 m | 0 s |

**Accepted limits:** a logger somewhere with worse multipath than the desk
(HDOP under 2.2 but large errors) could still count a little. At HDOP 1,
wander beyond about ±5 m counts (see REQ-MOVE-002).

**Changes:** v2 (2026-12-16) follows REQ-MOVE-002 v2, the 5 m threshold.
