#pragma once
// The trip shown on the logger screen. A trip starts when the logger is
// switched on and ends when it enters Transfer mode; going back to Logging
// starts a new one. It's kept in RAM only: the app works out trips for itself
// from the data streams, so nothing here is saved or rebuilt from the card.
//
// Counts, for this trip:
//   - catches per button, less the ones undone
//   - distance moved and time on the water, by the movement rule in
//     docs/metrics.md (move_meter.h), over the track points logged
//   - track points logged

#include <stdint.h>
#include <time.h>

#include "config.h"

namespace trip {

struct Meter {
  uint32_t startMs = 0;   // millis() when the trip started
  time_t startUtc = 0;    // its UTC time, once the clock is set (0 until then)
  uint32_t catches[MAX_ANGLERS] = {};  // by button
  double distanceM = 0;
  uint32_t waterS = 0;
  uint32_t points = 0;
};

// A catch, as an undo row names it: this boot's number and the catch's uptime.
struct CatchRef {
  uint32_t boot = 0;
  uint32_t uptimeMs = 0;
  time_t utc = 0;  // 0 if the clock wasn't set
};

// Starts a new trip from zero. nowUtc is 0 if the clock isn't set yet.
void start(uint32_t nowMs, time_t nowUtc);

// Fills in the start time once the clock is set.
void clockSet(time_t nowUtc, uint32_t nowMs);

// Live updates from the logger. Pass lat, lng and hdop as written to the log.
void onTrackPoint(time_t utc, double lat, double lng, double hdop);
void onCatch(int button, const CatchRef& ref);

// The button's most recent catch this trip that can still be undone. False if none.
bool lastCatch(int button, CatchRef& out);
// Undoes the catch lastCatch() returned (call after logging the undo row).
void onUndo(int button);

const Meter& meter();

}  // namespace trip
