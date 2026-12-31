#pragma once
// The home area, for auto-off: the same home as the trip meter's geofence
// (trip_meter.h, geofence.h). At home (or with no GPS fix this start), the
// logger may switch itself off after AUTO_OFF_MS idle; while a trip is under
// way it never does. The phone app sets it over Bluetooth (SET_HOME); the
// console can set it too. A /home.txt left on the card by beta b137 is taken
// over once if no home is set.

#include <stdint.h>

#include "config.h"

namespace home {

struct Area {
  bool set = false;
  double lat = 0, lng = 0;
  uint16_t radiusM = HOME_DEFAULT_RADIUS_M;
};

// Loads /home.txt (no file or no card: not set).
void begin();
// If begin() couldn't read the card, tries again once it's there.
void reloadIfNeeded();

const Area& get();

// Saves to the card and applies. radiusM 0 = HOME_DEFAULT_RADIUS_M. False if
// the values are out of range or the card write failed (nothing changes then).
bool set(double lat, double lng, uint16_t radiusM);
// Forgets the home area (deletes /home.txt). False if the card write failed.
bool clear();

// Where the logger is right now, for auto-off.
enum class Where : uint8_t {
  Home,     // inside the home area
  Away,     // outside it: never switch off
  Unknown,  // no good fix this start (indoors, or just switched on): treated as home
};
Where where(uint32_t nowMs);
const char* whereName(Where w);

// Metres between two points (haversine).
double distanceM(double lat1, double lng1, double lat2, double lng2);

}  // namespace home
