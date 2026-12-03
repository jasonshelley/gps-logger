#include "trip_meter.h"

#include <Arduino.h>
#include <Preferences.h>

#include <vector>

#include "move_meter.h"

namespace trip {

static Meter s_meter;
// The movement rule runs over this boot's points; what earlier boots of the
// same trip added is in s_baseDistanceM and s_baseWaterS.
static movemeter::Meter s_move;
static double s_baseDistanceM = 0;
static uint32_t s_baseWaterS = 0;
static int64_t s_lastSaveUtc = 0;
static uint32_t s_day = 0;  // the trip's local date as yyyymmdd, 0 until the clock is set
static const int64_t kSaveEveryS = 5 * 60;

// Each button's recent catches this trip, oldest first, for undo. Only the last
// kRecentMax are kept; older catches still count but can't be undone.
static const size_t kRecentMax = 50;
static std::vector<CatchRef> s_recent[MAX_ANGLERS];

void save() {
  Preferences p;
  if (!p.begin("trip", false)) return;
  p.putBool("set", true);
  p.putULong("day", s_day);
  p.putLong64("start", (int64_t)s_meter.startUtc);
  p.putBytes("catches", s_meter.catches, sizeof(s_meter.catches));
  p.putDouble("dist", s_meter.distanceM);
  p.putULong("water", s_meter.waterS);
  p.putULong("points", s_meter.points);
  p.end();
}

void begin(uint32_t nowMs) {
  s_meter = Meter();
  s_meter.startMs = nowMs;
  s_move.clear();
  for (auto& r : s_recent) r.clear();
  Preferences p;
  if (p.begin("trip", true)) {
    if (p.getBool("set", false)) {
      s_day = p.getULong("day", 0);
      s_meter.startUtc = (time_t)p.getLong64("start", 0);
      if (p.getBytesLength("catches") == sizeof(s_meter.catches))
        p.getBytes("catches", s_meter.catches, sizeof(s_meter.catches));
      s_meter.distanceM = p.getDouble("dist", 0);
      s_meter.waterS = p.getULong("water", 0);
      s_meter.points = p.getULong("points", 0);
    }
    p.end();
  }
  s_baseDistanceM = s_meter.distanceM;
  s_baseWaterS = s_meter.waterS;
}

static uint32_t localDay(time_t utc) {
  struct tm tm;
  localtime_r(&utc, &tm);
  return (uint32_t)(tm.tm_year + 1900) * 10000 + (tm.tm_mon + 1) * 100 + tm.tm_mday;
}

// A new local day starts a new trip from zero. Before the clock is set
// (utc 0) the day can't be told, so the saved trip carries on.
static void checkDay(time_t utc, uint32_t nowMs) {
  if (utc <= 0) return;
  uint32_t day = localDay(utc);
  if (day == s_day) return;
  if (s_day != 0) {
    s_meter = Meter();
    s_meter.startMs = nowMs;
    s_meter.startUtc = utc;
    s_move.clear();
    s_baseDistanceM = 0;
    s_baseWaterS = 0;
    for (auto& r : s_recent) r.clear();
  }
  s_day = day;
  save();
}

void clockSet(time_t nowUtc, uint32_t nowMs) {
  checkDay(nowUtc, nowMs);
  if (s_meter.startUtc == 0) {
    s_meter.startUtc = nowUtc - (time_t)((nowMs - s_meter.startMs) / 1000);
    save();
  }
}

void onTrackPoint(time_t utc, double lat, double lng, double hdop) {
  checkDay(utc, millis());
  s_meter.points++;
  s_move.add(utc, lat, lng, hdop);
  s_meter.distanceM = s_baseDistanceM + s_move.distanceM();
  s_meter.waterS = s_baseWaterS + s_move.waterS();
  if (utc - s_lastSaveUtc >= kSaveEveryS || utc < s_lastSaveUtc) {
    s_lastSaveUtc = utc;
    save();
  }
}

void onCatch(int b, const CatchRef& ref) {
  if (b < 0 || b >= MAX_ANGLERS) return;
  checkDay(ref.utc, millis());
  s_meter.catches[b]++;
  s_recent[b].push_back(ref);
  if (s_recent[b].size() > kRecentMax) s_recent[b].erase(s_recent[b].begin());
  save();
}

bool lastCatch(int b, CatchRef& out) {
  if (b < 0 || b >= MAX_ANGLERS || s_recent[b].empty()) return false;
  out = s_recent[b].back();
  return true;
}

void onUndo(int b) {
  if (b < 0 || b >= MAX_ANGLERS || s_recent[b].empty()) return;
  s_recent[b].pop_back();
  if (s_meter.catches[b] > 0) s_meter.catches[b]--;
  save();
}

const Meter& meter() { return s_meter; }

}  // namespace trip
