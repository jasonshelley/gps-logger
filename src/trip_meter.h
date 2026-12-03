#pragma once
// The trip shown on the logger screen is the local calendar day: it starts
// from zero with the first track point or catch of a new day, and carries on
// through any switch-offs and Transfer mode on the same day. (Wanted later: a
// home geofence, with a trip being the time outside it.) It's kept in NVS: catches are saved as they happen, distance and time on the
// water every few minutes and when the logger switches off, so a sudden power
// loss costs at most a few minutes of distance. (The app works out trips for
// itself from the data streams.)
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

// At boot: carries on the trip saved in NVS (or starts one if there's none).
void begin(uint32_t nowMs);

// Saves the trip to NVS now (before switching off).
void save();

// Fills in the start time once the clock is set.
void clockSet(time_t nowUtc, uint32_t nowMs);

// Live updates from the logger. Pass lat, lng and hdop as written to the log.
void onTrackPoint(time_t utc, double lat, double lng, double hdop);
void onCatch(int button, const CatchRef& ref);

// The button's most recent catch since this boot that can still be undone.
// False if none. (Catches from before a restart still count, but can't be undone.)
bool lastCatch(int button, CatchRef& out);
// Undoes the catch lastCatch() returned (call after logging the undo row).
void onUndo(int button);

const Meter& meter();

}  // namespace trip
