#include "gps.h"

#include <Arduino.h>

#include "clock.h"
#include "config.h"

namespace gpsrx {

static TinyGPSPlus s_gps;
static uint32_t s_lastByteMs = 0;
static bool s_anyByte = false;
static GoodFix s_lastGood;
static bool s_powered = false;

// One row per fix. The GPS sends the same fix in up to three sentences a second
// (RMC, GGA and GLL, each with a position), so the sentences of one fix (same
// NMEA time) are gathered into s_building, and it's handed out once the next
// fix's first sentence arrives, or after kEpochDoneMs with nothing new.
static const uint32_t kEpochDoneMs = 1500;
static GoodFix s_building;          // the fix whose sentences are still arriving
static uint32_t s_buildingTime = 0; // its NMEA time, hhmmsscc
static GoodFix s_done;              // the last complete fix, not yet taken
static bool s_doneReady = false;

void begin() {
  if (s_powered) return;
  pinMode(PIN_GPS_POWER, OUTPUT);
  digitalWrite(PIN_GPS_POWER, LOW);  // transistor on: the GPS gets 3V3
  // Serial1.begin() returns straight away; there's nothing to wait for.
  Serial1.begin(GPS_BAUD, SERIAL_8N1, PIN_GPS_RX, PIN_GPS_TX);
  s_powered = true;
}

void powerOff() {
  Serial1.end();
  // Both UART pins high-impedance: an idle-high TX would back-power the GPS.
  pinMode(PIN_GPS_TX, INPUT);
  pinMode(PIN_GPS_RX, INPUT);
  // Release the pin rather than drive it high: the 10k base pull-up turns the
  // transistor off, and it stays off through deep sleep, when no pin is driven.
  pinMode(PIN_GPS_POWER, INPUT);
  s_powered = false;
  s_anyByte = false;  // "comms OK" goes false straight away
  s_building = GoodFix();
  s_doneReady = false;
}

bool powered() { return s_powered; }

// The parser's current location as a fix, whatever its HDOP.
static bool snapshot(GoodFix& f, uint32_t nowMs) {
  TinyGPSLocation& loc = s_gps.location;
  if (!loc.isValid() || loc.age() > 2000) return false;

  f.valid = true;
  f.lat = loc.lat();  // clears isUpdated()
  f.lng = loc.lng();
  f.altValid = s_gps.altitude.isValid();
  f.altM = f.altValid ? s_gps.altitude.meters() : 0;
  f.speedValid = s_gps.speed.isValid();
  f.speedKmh = f.speedValid ? s_gps.speed.kmph() : 0;
  f.courseValid = s_gps.course.isValid();
  f.courseDeg = f.courseValid ? s_gps.course.deg() : 0;
  f.hdop = hdop();
  f.satsTracked = s_gps.satellitesStats.nrSatsTracked();
  f.satsVisible = s_gps.satellitesStats.nrSatsVisible();
  f.quality = (int)loc.Quality();
  f.mode = (char)loc.Mode();
  f.utc = clk::isSet() ? clk::now() : 0;
  f.atMs = nowMs;
  return true;
}

static void finishEpoch() {
  s_done = s_building;
  s_doneReady = true;
  s_building = GoodFix();
  if (s_done.hdop <= MAX_HDOP) s_lastGood = s_done;
}

bool poll(uint32_t nowMs) {
  // Bounded so a flood of bytes can't starve the rest of the loop.
  for (int n = 0; n < 512 && Serial1.available() > 0; n++) {
    s_lastByteMs = nowMs;
    s_anyByte = true;
    if (s_gps.encode((char)Serial1.read())) {
      clk::syncFromGps(s_gps);
      if (s_gps.location.isUpdated()) {
        uint32_t t = s_gps.time.isValid() ? s_gps.time.value() : 0;
        GoodFix f;
        if (snapshot(f, nowMs)) {  // clears isUpdated() so each sentence counts once
          if (s_building.valid && t != s_buildingTime) finishEpoch();
          s_building = f;  // later sentences of the same fix fill in more fields
          s_buildingTime = t;
        } else {
          (void)s_gps.location.rawLat();
        }
      }
    }
  }
  if (s_building.valid && nowMs - s_building.atMs > kEpochDoneMs) finishEpoch();
  return s_doneReady;
}

TinyGPSPlus& parser() { return s_gps; }

double hdop() { return s_gps.hdop.isValid() ? s_gps.hdop.hdop() : 100.0; }

bool commsOk(uint32_t nowMs) { return s_anyByte && nowMs - s_lastByteMs < GPS_COMMS_TIMEOUT_MS; }

bool hasLock(uint32_t nowMs) {
  return s_lastGood.valid && s_lastGood.atMs != 0 && nowMs - s_lastGood.atMs < LOCK_TIMEOUT_MS &&
         hdop() <= MAX_HDOP;
}

bool currentFix(GoodFix& f, uint32_t nowMs) {
  (void)nowMs;
  if (!s_doneReady) return false;
  f = s_done;
  s_doneReady = false;
  return true;
}

bool currentGoodFix(GoodFix& f, uint32_t nowMs) {
  // The freshest position: the fix still arriving, or the last complete one.
  const GoodFix& c = s_building.valid ? s_building : s_done;
  if (!c.valid || nowMs - c.atMs > 2000 || c.hdop > MAX_HDOP) return false;
  f = c;
  return true;
}

const GoodFix& lastGoodFix() { return s_lastGood; }

void setLastGoodFix(const GoodFix& f) { s_lastGood = f; }

}  // namespace gpsrx
