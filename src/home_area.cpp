#include "home_area.h"

#include <Arduino.h>
#include <SD.h>
#include <math.h>

#include "gps.h"
#include "storage.h"
#include "trip_meter.h"

namespace home {

// There is one home: the trip meter's geofence (trip_meter.h, kept in NVS). The
// home area for auto-off is that same place. Beta b137 kept its own home in
// /home.txt on the card; if the trip meter has none, that one is taken over once.
static Area s_area;
static bool s_imported = false;  // /home.txt dealt with (taken over, or none)

static bool valid(double lat, double lng) {
  return lat >= -90 && lat <= 90 && lng >= -180 && lng <= 180 && !(lat == 0 && lng == 0);
}

static void importOldFile() {
  if (s_imported || !storage::mounted()) return;
  s_imported = true;
  if (trip::hasHome()) return;
  File f = SD.open(HOME_FILE, FILE_READ);
  if (!f) return;
  char line[64];
  while (f.available()) {
    size_t n = f.readBytesUntil('\n', line, sizeof(line) - 1);
    line[n] = 0;
    if (!line[0] || line[0] == '#' || line[0] == '\r') continue;
    double lat, lng;
    unsigned r = 0;
    int got = sscanf(line, "%lf,%lf,%u", &lat, &lng, &r);
    if (got >= 2 && valid(lat, lng)) {
      uint16_t radius = (got == 3 && r >= 20 && r <= 5000) ? (uint16_t)r : HOME_DEFAULT_RADIUS_M;
      trip::setHome(true, lat, lng, radius);
      Serial.printf("[home] took over %s: %.6f,%.6f radius %u m\n", HOME_FILE, lat, lng, radius);
    }
    break;
  }
  f.close();
}

void begin() {}  // the trip meter isn't loaded yet; reloadIfNeeded() does the rest

void reloadIfNeeded() { importOldFile(); }

const Area& get() {
  trip::home(s_area.set, s_area.lat, s_area.lng, s_area.radiusM);
  return s_area;
}

bool set(double lat, double lng, uint16_t radiusM) {
  if (!valid(lat, lng)) return false;
  if (radiusM == 0) radiusM = HOME_DEFAULT_RADIUS_M;
  if (radiusM < 20 || radiusM > 5000) return false;
  s_imported = true;
  trip::setHome(true, lat, lng, radiusM);
  return true;
}

bool clear() {
  s_imported = true;
  trip::setHome(false, 0, 0, 0);
  return true;
}

double distanceM(double lat1, double lng1, double lat2, double lng2) {
  const double r = 6371000.0, k = M_PI / 180.0;
  double dLat = (lat2 - lat1) * k, dLng = (lng2 - lng1) * k;
  double a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1 * k) * cos(lat2 * k) * sin(dLng / 2) * sin(dLng / 2);
  return 2 * r * asin(sqrt(a));
}

Where where(uint32_t nowMs) {
  // Only a fix from this start counts: the one seeded from the card at boot may
  // be from before the logger was carried home.
  const GoodFix& f = gpsrx::lastGoodFix();
  if (!f.valid || f.atMs == 0) return Where::Unknown;
  // With a home: away while a trip is under way. The geofence only starts a trip
  // after 30 good fixes in a row 100 m past the circle, and ends it after 30 in a
  // row back inside, so GPS wander indoors doesn't count as leaving.
  if (trip::hasHome()) return trip::atHome() ? Where::Home : Where::Away;
  // No home set: a recent fix means outdoors, so play safe and stay on. With
  // the fix gone stale (taken indoors), it may switch off.
  return nowMs - f.atMs < HOME_UNSET_FIX_STALE_MS ? Where::Away : Where::Unknown;
}

const char* whereName(Where w) {
  switch (w) {
    case Where::Home: return "home";
    case Where::Away: return "away";
    default: return "unknown";
  }
}

}  // namespace home
