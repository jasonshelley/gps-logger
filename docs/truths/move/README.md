# Movement rule

Distance moved and time on the water, worked out from logged track points.
The logger's screen, the logger's log rule and the phone app all use this rule,
and must give the same numbers for the same rows.

Implemented by three units:

| Unit | Code | Role |
|---|---|---|
| Firmware movement meter | `src/move_meter.*` (C++) | Logger screen and log rule |
| App movement meter | `app/lib/core/move_meter.dart` (Dart) | Trips, totals, map |
| Reference | `tools/metrics.py` (Python) | Produces the expected numbers |

## Terms used in these truths

- **Track point:** a `track` row with a time, latitude, longitude and HDOP, as
  written to the card (6 decimals for position, 1 for HDOP).
- **Counted point:** a track point with HDOP of 5 or less (REQ-MOVE-004).
- **Threshold:** max(5 m, 5 m × the point's HDOP³) (REQ-MOVE-002).
- **Reference point:** the position the last move ended at, or the first counted point of
  a segment.
- **Segment:** a run of counted points with no gap over 15 minutes
  (REQ-MOVE-005).
- **Move:** a point at least the threshold from the reference point: from rest,
  only after 30 s outside; once moving, straight away (REQ-MOVE-003).

## Truths

| ID | Title |
|---|---|
| [REQ-MOVE-001](REQ-MOVE-001.md) | Distance between two points is great-circle on a fixed sphere |
| [REQ-MOVE-002](REQ-MOVE-002.md) | The movement threshold grows steeply with HDOP |
| [REQ-MOVE-003](REQ-MOVE-003.md) | Starting to move takes 30 s outside the threshold; after that every point counts |
| [REQ-MOVE-004](REQ-MOVE-004.md) | Points with HDOP over 5 are ignored |
| [REQ-MOVE-005](REQ-MOVE-005.md) | A gap over 15 minutes starts a new segment |
| [REQ-MOVE-006](REQ-MOVE-006.md) | Time on the water runs from first move to last in each segment |
| [REQ-MOVE-007](REQ-MOVE-007.md) | A logger sitting still adds no distance or time |
| [REQ-MOVE-008](REQ-MOVE-008.md) | A moving boat's distance and time are close to the truth |
| [REQ-MOVE-009](REQ-MOVE-009.md) | The logger and the app give identical numbers |

001 to 006 define the rule. 007 and 008 say how well it must work in the real
world, with tolerances. 009 says every implementation must agree exactly.
