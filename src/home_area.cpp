#include "home_area.h"

#include <Arduino.h>
#include <SD.h>
#include <math.h>

#include "gps.h"
#include "storage.h"

namespace home {

static Area s_area;
static bool s_tried = false;  // begin() read the card (file or no file)

static bool valid(double lat, double lng) {
  return lat >= -90 && lat <= 90 && lng >= -180 && lng <= 180 && !(lat == 0 && lng == 0);
}

static void load() {
  s_tried = true;
  s_area = Area();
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
      s_area.set = true;
      s_area.lat = lat;
      s_area.lng = lng;
      s_area.radiusM = (got == 3 && r > 0 && r <= 65535) ? (uint16_t)r : HOME_DEFAULT_RADIUS_M;
    }
    break;
  }
  f.close();
  if (s_area.set)
    Serial.printf("[home] %.6f,%.6f radius %u m\n", s_area.lat, s_area.lng, s_area.radiusM);
  else
    Serial.println("[home] not set");
}

void begin() {
  if (storage::mounted()) load();
}

void reloadIfNeeded() {
  if (!s_tried && storage::mounted()) load();
}

const Area& get() { return s_area; }

bool set(double lat, double lng, uint16_t radiusM) {
  if (!valid(lat, lng)) return false;
  if (radiusM == 0) radiusM = HOME_DEFAULT_RADIUS_M;
  if (!storage::ensureMounted(millis())) return false;
  File f = SD.open(HOME_TMP_FILE, FILE_WRITE);
  if (!f) return false;
  bool ok = f.printf("# Home area: latitude,longitude,radius_m. Set by the phone app.\n%.7f,%.7f,%u\n",
                     lat, lng, radiusM) > 0;
  f.close();
  if (!ok) return false;
  if (SD.exists(HOME_FILE) && !SD.remove(HOME_FILE)) return false;
  if (!SD.rename(HOME_TMP_FILE, HOME_FILE)) return false;
  s_tried = true;
  s_area.set = true;
  s_area.lat = lat;
  s_area.lng = lng;
  s_area.radiusM = radiusM;
  return true;
}

bool clear() {
  if (!storage::ensureMounted(millis())) return false;
  if (SD.exists(HOME_FILE) && !SD.remove(HOME_FILE)) return false;
  s_tried = true;
  s_area = Area();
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
  if (s_area.set)
    return distanceM(f.lat, f.lng, s_area.lat, s_area.lng) > s_area.radiusM ? Where::Away : Where::Home;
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
