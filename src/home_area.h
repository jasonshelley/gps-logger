#pragma once
// The home area: a point and a radius. Inside it (or with no GPS fix this
// start), the logger may switch itself off after AUTO_OFF_MS idle. Outside it,
// it never does. Kept on the card in /home.txt, readable and editable by hand:
//
//   # Home area: latitude,longitude,radius_m
//   -33.8568000,151.2153000,500
//
// The phone app sets it over Bluetooth (SET_HOME); the console can set it too.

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
