#include "track_logger.h"
#include "demo.h"

#include <Arduino.h>
#include <esp_system.h>

#include "anglers.h"
#include "battery.h"
#include "clock.h"
#include "config.h"
#include "datalog.h"
#include "fw_version.h"
#include "gps.h"
#include "power.h"
#include "move_meter.h"
#include "trip_meter.h"
#include "game.h"

namespace tracklog {

static_assert(MAX_HDOP == movemeter::kMaxHdop, "the GPS filter and the movement rule must agree");

// The log rule runs the movement rule over every good fix (not just the logged
// ones) to decide whether we're moving.
static movemeter::Meter s_detector;
static bool s_haveLogged = false;  // a point logged since boot
static uint32_t s_lastLogMs = 0;
static bool s_haveMove = false;
static uint32_t s_lastMoveMs = 0;

static bool s_clockLogged = false;
static bool s_powerLogged = false;
static uint32_t s_lastPowerMs = 0;

// ---- Formatting ----

struct Out {
  char* p;
  char* end;
  void str(const char* s) {
    int n = snprintf(p, end - p, "%s", s);
    if (n > 0) p += (n < end - p) ? n : (end - p - 1);
  }
  void comma() { str(","); }
  void num(bool valid, double v, int decimals) {
    if (!valid) return;
    char tmp[24];
    snprintf(tmp, sizeof(tmp), "%.*f", decimals, v);
    str(tmp);
  }
  void u(uint32_t v) {
    char tmp[12];
    snprintf(tmp, sizeof(tmp), "%lu", (unsigned long)v);
    str(tmp);
  }
  void time(time_t utc) {
    if (!utc) return;
    char tmp[24];
    clk::formatIsoUtc(utc, tmp, sizeof(tmp));
    str(tmp);
  }
  // Free text: commas and line breaks would break the CSV, so they become spaces.
  void text(const char* s) {
    while (*s && p < end - 1) {
      char c = *s++;
      *p++ = (c == ',' || c == '\n' || c == '\r') ? ' ' : c;
    }
    *p = 0;
  }
};

static time_t nowUtc() { return clk::isSet() ? clk::now() : 0; }

// A value as the log writes it, so the live meter sees exactly what a reader of the file sees.
static double asLogged(double v, int decimals) {
  char tmp[24];
  snprintf(tmp, sizeof(tmp), "%.*f", decimals, v);
  return atof(tmp);
}

// Writes an events row: time_utc,boot,uptime_ms,type,button,person_id,name,lat,lon,fix_age_s,detail
// button is 0-based here (-1: none) and 1-based in the file.
static bool writeEvent(time_t utc, uint32_t uptimeMs, const char* type, int button, const GoodFix* fix, long ageS,
                       const char* detail) {
  char row[LOG_ROW_MAX];
  Out o{row, row + sizeof(row)};
  row[0] = 0;
  o.time(utc);
  o.comma();
  o.u(datalog::bootId());
  o.comma();
  o.u(uptimeMs);
  o.comma();
  o.str(type);
  o.comma();
  if (button >= 0) {
    const anglers::Angler& a = anglers::get(button);
    o.u(button + 1);
    o.comma();
    o.u(a.id);
    o.comma();
    o.str(a.name);
  } else {
    o.comma();  // empty button, person_id and name
    o.comma();
  }
  o.comma();
  bool pos = fix && fix->valid;
  o.num(pos, pos ? fix->lat : 0, 6);
  o.comma();
  o.num(pos, pos ? fix->lng : 0, 6);
  o.comma();
  o.num(ageS >= 0, (double)ageS, 0);
  o.comma();
  o.text(detail ? detail : "");
  return datalog::append(datalog::Events, utc, row);
}

// ---- Public ----

void begin(const char* mode) {
  trip::begin(millis());
  play::begin();
  demo::begin();
  char detail[96];
  snprintf(detail, sizeof(detail), "fw %s reset %d mode %s", FW_VERSION, (int)esp_reset_reason(), mode);
  writeEvent(0, millis(), "boot", -1, nullptr, -1, detail);
}

// The log rule (docs/metrics.md, "Logging"). Called for every good fix.
static bool shouldLog(const GoodFix& fix, uint32_t nowMs) {
  bool moved = s_detector.add(fix.utc, fix.lat, fix.lng, fix.hdop) > 0;
  if (moved) {
    s_haveMove = true;
    s_lastMoveMs = nowMs;
  }
  if (!s_haveLogged || moved) return true;  // first point since boot, or a move
  uint32_t dt = nowMs - s_lastLogMs;
  bool moving = s_haveMove && nowMs - s_lastMoveMs < LOG_MOVING_HOLD_MS;
  if (moving && dt >= LOG_MIN_INTERVAL_MS) return true;
  return dt >= LOG_STATIONARY_INTERVAL_MS;
}

void onLocation(const GoodFix& fix, uint32_t nowMs) {
  if (!fix.valid || fix.utc == 0) return;  // track points always have a time
  if (!shouldLog(fix, nowMs)) return;

  // time_utc,lat,lon,alt_m,speed_kmh,course_deg,hdop,sats_tracked,sats_visible,fix_quality,fix_mode
  char row[LOG_ROW_MAX];
  Out o{row, row + sizeof(row)};
  row[0] = 0;
  o.time(fix.utc);
  o.comma();
  o.num(true, fix.lat, 6);
  o.comma();
  o.num(true, fix.lng, 6);
  o.comma();
  o.num(fix.altValid, fix.altM, 2);
  o.comma();
  o.num(fix.speedValid, fix.speedKmh, 2);
  o.comma();
  o.num(fix.courseValid, fix.courseDeg, 2);
  o.comma();
  o.num(true, fix.hdop, 1);
  o.comma();
  o.u(fix.satsTracked);
  o.comma();
  o.u(fix.satsVisible);
  o.comma();
  o.u((uint32_t)fix.quality);
  o.comma();
  char m[2] = {fix.mode ? fix.mode : 'N', 0};
  o.str(m);
  datalog::append(datalog::Track, fix.utc, row);

  play::onTrackPoint(fix.utc, fix.speedValid ? fix.speedKmh : 0);  // drifts, for the game
  fence::Change change =
      trip::onTrackPoint(fix.utc, asLogged(fix.lat, 6), asLogged(fix.lng, 6), asLogged(fix.hdop, 1));
  // Trips by the home geofence: logged at the time it really left or got back,
  // so the app splits trips at the same moments.
  if (change == fence::Change::Left) {
    writeEvent(trip::changedAt(), nowMs, "trip_start", -1, nullptr, -1, "left home");
    Serial.println("[trip] left home: a trip started");
  } else if (change == fence::Change::Returned) {
    writeEvent(trip::changedAt(), nowMs, "trip_end", -1, nullptr, -1, "back home");
    Serial.println("[trip] back home: the trip ended");
  }
  // Where it spent the night (base_spot.h), so the app can group sessions into trips.
  double blat, blon;
  if (trip::takeBaseChange(blat, blon)) {
    char detail[64];
    if (trip::baseIsHome()) snprintf(detail, sizeof(detail), "home");
    else snprintf(detail, sizeof(detail), "%.6f %.6f night %u", blat, blon, (unsigned)trip::away().nights);
    writeEvent(fix.utc, nowMs, "base", -1, nullptr, -1, detail);
    Serial.printf("[trip] base: %s\n", detail);
  }
  s_haveLogged = true;
  s_lastLogMs = nowMs;
}

bool logCatch(int button, uint32_t nowMs) {
  if (button < 0 || button >= anglers::count()) return false;
  GoodFix cur;
  bool fresh = gpsrx::currentGoodFix(cur, nowMs);
  const GoodFix& fix = fresh ? cur : gpsrx::lastGoodFix();
  time_t utc = nowUtc();

  long ageS = -1;
  if (fresh) {
    ageS = 0;
  } else if (fix.valid) {
    if (fix.atMs) ageS = (long)((nowMs - fix.atMs) / 1000);
    else if (fix.utc && utc) ageS = (long)(utc - fix.utc);
  }

  bool ok = writeEvent(utc, nowMs, "catch", button, &fix, ageS, "");
  trip::CatchRef ref;
  ref.boot = datalog::bootId();
  ref.uptimeMs = nowMs;
  ref.utc = utc;
  trip::onCatch(button, ref);
  play::onCatch(button, utc, fix.valid, fix.lat, fix.lng);
  Serial.printf("[log] %s catch, button %d (fix %s, age %ld s)\n", anglers::get(button).name, button + 1,
                fresh ? "current" : (fix.valid ? "last good" : "none"), ageS);
  return ok;
}

UndoResult logUndo(int button, uint32_t nowMs) {
  if (button < 0 || button >= anglers::count()) return UndoResult::NothingToUndo;
  trip::CatchRef c;
  if (!trip::lastCatch(button, c)) return UndoResult::NothingToUndo;
  // The detail names the catch by boot and uptime: "catch 12:345678".
  char detail[40];
  snprintf(detail, sizeof(detail), "catch %lu:%lu", (unsigned long)c.boot, (unsigned long)c.uptimeMs);
  bool ok = writeEvent(nowUtc(), nowMs, "undo", button, nullptr, -1, detail);
  trip::onUndo(button);
  play::onUndo(button);
  Serial.printf("[log] %s undo, button %d (%s)\n", anglers::get(button).name, button + 1, detail);
  return ok ? UndoResult::Undone : UndoResult::NotSaved;
}

void logMode(bool transfer, uint32_t nowMs) {
  writeEvent(nowUtc(), nowMs, "mode", -1, nullptr, -1, transfer ? "transfer" : "logging");
  // The trip (the day) carries on through Transfer mode; save
  // it in case the logger is switched off from there.
  if (transfer) trip::save();
}

void logHome(uint32_t nowMs) {
  bool set;
  double lat, lon;
  uint16_t r;
  trip::home(set, lat, lon, r);
  char detail[64];
  if (set) snprintf(detail, sizeof(detail), "%.6f %.6f %u", lat, lon, (unsigned)r);
  else snprintf(detail, sizeof(detail), "none");
  writeEvent(nowUtc(), nowMs, "home", -1, nullptr, -1, detail);
}

void logAnglers(uint32_t nowMs) {
  char detail[LOG_ROW_MAX - 64];
  anglers::describe(detail, sizeof(detail));
  writeEvent(nowUtc(), nowMs, "anglers", -1, nullptr, -1, detail);
}

uint32_t lastMoveMs() { return s_haveMove ? s_lastMoveMs : 0; }

void logEvent(const char* type, const char* detail, uint32_t nowMs) {
  writeEvent(nowUtc(), nowMs, type, -1, nullptr, -1, detail);
}

static void logPower(uint32_t nowMs, bool transfer, uint8_t backlightPct) {
  // time_utc,boot,uptime_ms,battery_mv,source,mode,backlight_pct
  const char* src = battery::source() == battery::Source::Battery    ? "battery"
                    : battery::source() == battery::Source::External ? "external"
                                                                     : "unknown";
  char row[LOG_ROW_MAX];
  Out o{row, row + sizeof(row)};
  row[0] = 0;
  time_t utc = nowUtc();
  o.time(utc);
  o.comma();
  o.u(datalog::bootId());
  o.comma();
  o.u(nowMs);
  o.comma();
  o.u(battery::millivolts());
  o.comma();
  o.str(src);
  o.comma();
  o.str(transfer ? "transfer" : "logging");
  o.comma();
  o.u(backlightPct);
  datalog::append(datalog::Power, utc, row);
}

// The safe shutdown (config.h BATT_SHUTDOWN_MV; off while it's 0).
static void checkShutdown(uint32_t nowMs) {
  static bool s_low = false;
  static uint32_t s_lowSinceMs = 0;
  bool low = BATT_SHUTDOWN_MV > 0 && battery::source() == battery::Source::Battery &&
             battery::millivolts() <= BATT_SHUTDOWN_MV;
  if (!low) {
    s_low = false;
    return;
  }
  if (!s_low) {
    s_low = true;
    s_lowSinceMs = nowMs;
  }
  if (nowMs - s_lowSinceMs < BATT_SHUTDOWN_HOLD_MS) return;
  char detail[32];
  snprintf(detail, sizeof(detail), "low battery %u mV", battery::millivolts());
  power::off(detail);
}

void tick(uint32_t nowMs, bool transfer, uint8_t backlightPct) {
  if (!s_clockLogged && clk::isSet()) {
    // Gives every undated row of this boot its time: utc - (uptime_ms - row's uptime_ms) / 1000.
    s_clockLogged = true;
    time_t utc = clk::now();
    trip::clockSet(utc, nowMs);
    writeEvent(utc, nowMs, "clock", -1, nullptr, -1, "");
  }
  // On a low battery, log more often, so the data shows closely when the logger
  // finally browns out. Nothing stops the logger early: runs to empty are what
  // the app learns the battery curve from.
  bool low = battery::source() == battery::Source::Battery && battery::millivolts() <= BATT_LOW_MV;
  uint32_t interval = low ? POWER_LOG_LOW_INTERVAL_MS : POWER_LOG_INTERVAL_MS;
  if (!s_powerLogged || nowMs - s_lastPowerMs >= interval) {
    s_powerLogged = true;
    s_lastPowerMs = nowMs;
    logPower(nowMs, transfer, backlightPct);
  }
  datalog::tick(nowMs);
  checkShutdown(nowMs);
}

}  // namespace tracklog
