#include "gps.h"

#include <Arduino.h>
#include <Preferences.h>

#include "clock.h"
#include "config.h"

namespace gpsrx {

static TinyGPSPlus s_gps;
static uint32_t s_lastByteMs = 0;
static bool s_anyByte = false;
static uint32_t s_burstMs = 0;  // when this second's burst of lines began
static GoodFix s_lastGood;
static bool s_powered = false;

// The module's settings (gps_config.h), set again each time the GPS starts:
// kConfigDelayMs after its first byte, once it has finished starting up.
static const uint32_t kConfigDelayMs = 500;
static void writeToGps(const uint8_t* data, size_t len) { Serial1.write(data, len); }
static gpscfg::Configurator s_config(writeToGps);
static ubx::Parser s_ubx;
static uint8_t s_features = 0;
static bool s_featuresRead = false;
static bool s_configDue = false;
static uint32_t s_firstByteMs = 0;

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
  s_ubx.reset();
  s_configDue = true;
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
  s_configDue = false;
  s_config.stop();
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
  if (s_done.hdop <= MAX_HDOP) {
    s_lastGood = s_done;
    clk::atPosition(s_done.lat, s_done.lng);
  }
}

bool poll(uint32_t nowMs) {
  // Bounded so a flood of bytes can't starve the rest of the loop.
  for (int n = 0; n < 512 && Serial1.available() > 0; n++) {
    if (nowMs - s_lastByteMs > 100) s_burstMs = nowMs;
    s_lastByteMs = nowMs;
    if (!s_anyByte) s_firstByteMs = nowMs;
    s_anyByte = true;
    uint8_t byte = (uint8_t)Serial1.read();
    ubx::Parser::Result r = s_ubx.feed(byte);
    if (r == ubx::Parser::Result::Complete) s_config.onMessage(s_ubx.message(), nowMs);
    if (r != ubx::Parser::Result::NotUbx) continue;
    if (s_gps.encode((char)byte)) {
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
  if (s_configDue && s_anyByte && nowMs - s_firstByteMs >= kConfigDelayMs) {
    s_configDue = false;
    s_config.start(features(), nowMs);
  }
  s_config.poll(nowMs);
  return s_doneReady;
}

TinyGPSPlus& parser() { return s_gps; }

double hdop() { return s_gps.hdop.isValid() ? s_gps.hdop.hdop() : 100.0; }

bool commsOk(uint32_t nowMs) { return s_anyByte && nowMs - s_lastByteMs < GPS_COMMS_TIMEOUT_MS; }

uint32_t quietForMs(uint32_t nowMs) {
  if (!s_powered || !s_anyByte || s_configDue || s_config.busy() || Serial1.available() > 0) return 0;
  if (nowMs - s_lastByteMs < 30) return 0;
  int32_t left = (int32_t)(s_burstMs + 1000 - 40 - nowMs);
  return left > 0 ? left : 0;
}

bool hasLock(uint32_t nowMs) {
  return s_lastGood.valid && s_lastGood.atMs != 0 && nowMs - s_lastGood.atMs < LOCK_TIMEOUT_MS &&
         hdop() <= MAX_HDOP;
}

bool hasPosition(uint32_t nowMs) {
  (void)nowMs;  // the parser keeps the age
  return s_powered && s_gps.location.isValid() && s_gps.location.age() < LOCK_TIMEOUT_MS;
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

uint8_t features() {
  if (!s_featuresRead) {
    s_featuresRead = true;
    Preferences p;
    if (p.begin("gps", true)) {
      uint8_t f = p.getUChar("features", 0);
      if (gpscfg::valid(f)) s_features = f;
      p.end();
    }
  }
  return s_features;
}

bool setFeatures(uint8_t flags) {
  if (!gpscfg::valid(flags)) return false;
  s_features = flags;
  s_featuresRead = true;
  Preferences p;
  if (p.begin("gps", false)) {
    p.putUChar("features", flags);
    p.end();
  }
  s_config.stop();
  s_configDue = s_powered;
  return true;
}

const gpscfg::Configurator& config() { return s_config; }
bool featuresSettled() { return s_config.takeSettled(); }

void describeFeatures(char* out, size_t size) {
  uint8_t f = features();
  snprintf(out, size, "sea %s %s; southpan %s %s; power_save %s %s; chip %s",
           (f & gpscfg::kSea) ? "on" : "off", gpscfg::stateName(s_config.sea()),
           (f & gpscfg::kSouthPan) ? "on" : "off", gpscfg::stateName(s_config.southPan()),
           (f & gpscfg::kPowerSave) ? "on" : "off", gpscfg::stateName(s_config.powerSave()),
           s_config.hardware()[0] ? s_config.hardware() : "unknown");
}

uint8_t fixQuality() {
  if (!s_gps.location.isValid() || s_gps.location.age() > 5000) return 0;
  int q = (int)s_gps.location.Quality();
  if (q >= '0' && q <= '9') q -= '0';  // the library keeps GGA's character
  return q >= 0 && q <= 9 ? (uint8_t)q : 0;
}

const GoodFix& lastGoodFix() { return s_lastGood; }

void setLastGoodFix(const GoodFix& f) { s_lastGood = f; }

}  // namespace gpsrx
