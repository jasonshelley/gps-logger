#pragma once
// The trip shown on the logger screen:
//   - with a home set (from the app), the time outside the home geofence
//     (geofence.h). Away from home the circle is the base instead: where the
//     logger spent the night (base_spot.h), so each day's outing from a cabin
//     is a trip of its own. It starts from zero on leaving; back home, the screen keeps
//     showing it as the last trip until the next one starts.
//   - with no home, the local calendar day: it starts from zero with the first
//     track point or catch of a new day.
// Either way it carries on through switch-offs and Transfer mode. It's kept in NVS: catches are saved as they happen, distance and time on the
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
#include "geofence.h"

namespace trip {

struct Meter {
  uint32_t startMs = 0;   // millis() when the trip started
  time_t startUtc = 0;    // its UTC time, once the clock is set (0 until then)
  uint32_t catches[MAX_ANGLERS] = {};  // by button
  double distanceM = 0;
  uint32_t waterS = 0;
  uint32_t points = 0;
};

// Several days away (the anglers' "trip"; what this file calls a trip is their
// session): nights spent at the same base away from home (base_spot.h). It
// counts from the first night there, and is on from the second.
struct Away {
  bool on = false;        // two or more nights at the same base away from home
  uint32_t serial = 0;    // changes with each new place
  time_t startUtc = 0;    // when the first night's base was found
  uint16_t nights = 0;    // nights there so far, 0 when the base is home
  uint32_t catches[MAX_ANGLERS] = {};  // by button, since the first night there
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
// Returns Left or Returned when this point started or ended a trip (see changedAt()).
fence::Change onTrackPoint(time_t utc, double lat, double lng, double hdop);
// When the last trip started (after Left) or ended (after Returned).
time_t changedAt();

// The home geofence. setHome(false, ...) clears it: back to trips by day.
bool hasHome();
bool atHome();  // a home or base is set and no trip is under way
fence::Zone zone();  // home, its edge, or on a trip (always, with no home or base set)
// The base (where the logger spent the night) is home, or not found yet.
bool baseIsHome();
// The stay away from home, if any.
const Away& away();
// True once after a track point found the night's base (for the log); lat and
// lon are where, unless baseIsHome().
bool takeBaseChange(double& lat, double& lon);
void home(bool& set, double& lat, double& lon, uint16_t& radiusM);
void setHome(bool set, double lat, double lon, uint16_t radiusM);
void onCatch(int button, const CatchRef& ref);

// The button's most recent catch since this boot that can still be undone.
// False if none. (Catches from before a restart still count, but can't be undone.)
bool lastCatch(int button, CatchRef& out);
// Undoes the catch lastCatch() returned (call after logging the undo row).
void onUndo(int button);

const Meter& meter();

// A number that changes whenever a new trip starts (kept in NVS), so others can
// tell their trip-long state belongs to an old trip (the game, game.h).
uint32_t serial();

// Start fresh (the app's Settings, after the logs are archived): a new trip from
// zero now, as at the start of a new day.
void restart(uint32_t nowMs);

}  // namespace trip
