#include "trip_meter.h"

#include <Arduino.h>
#include <Preferences.h>

#include <vector>

#include "base_spot.h"
#include "clock.h"
#include "geofence.h"
#include "move_meter.h"

namespace trip {

static Meter s_meter;
// The movement rule runs over this boot's points; what earlier boots of the
// same trip added is in s_baseDistanceM and s_baseWaterS.
static movemeter::Meter s_move;
static double s_baseDistanceM = 0;
static uint32_t s_baseWaterS = 0;
static int64_t s_lastSaveUtc = 0;
static uint32_t s_serial = 0;  // bumped for each new trip (serial())
static uint32_t s_day = 0;  // the trip's local date as yyyymmdd, 0 until the clock is set
// With a home set, trips are the time outside its fence instead of days.
// s_move runs the movement rule over the points of a trip under way.
static fence::Fence s_fence;
// The home from the app, and the base: where the logger spent the night
// (base_spot.h). The fence's circle is the base, or home before there's one.
static fence::Home s_home;
struct Base {
  bool set = false;
  bool atHome = false;  // the base is the home circle
  double lat = 0, lon = 0;
};
static Base s_base;
static uint32_t s_baseNight = 0;  // the night the base was last found (base::night)
static base::Finder s_finder;
static bool s_baseChanged = false;  // for takeBaseChange()
// Nights at the same base away from home (several days away: a "trip" to the
// anglers; this namespace's trips are their sessions).
static Away s_away;

static fence::Home circle() {
  if (s_base.set && !s_base.atHome) {
    fence::Home h;
    h.set = true;
    h.lat = s_base.lat;
    h.lon = s_base.lon;
    h.radiusM = s_home.set ? s_home.radiusM : HOME_DEFAULT_RADIUS_M;
    return h;
  }
  return s_home;
}

static bool counting() { return !s_fence.home().set || s_fence.away(); }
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
  p.putULong("serial", s_serial);
  p.putLong64("start", (int64_t)s_meter.startUtc);
  p.putBytes("catches", s_meter.catches, sizeof(s_meter.catches));
  p.putDouble("dist", s_meter.distanceM);
  p.putULong("water", s_meter.waterS);
  p.putULong("points", s_meter.points);
  const fence::Home& h = s_home;
  const fence::State& st = s_fence.state();
  p.putBool("home", h.set);
  p.putDouble("hlat", h.lat);
  p.putDouble("hlon", h.lon);
  p.putUShort("hrad", h.radiusM);
  p.putBool("bset", s_base.set);
  p.putBool("bhome", s_base.atHome);
  p.putDouble("blat", s_base.lat);
  p.putDouble("blon", s_base.lon);
  p.putULong("bnight", s_baseNight);
  p.putULong("aser", s_away.serial);
  p.putLong64("astart", (int64_t)s_away.startUtc);
  p.putUShort("anights", s_away.nights);
  p.putBytes("acatch", s_away.catches, sizeof(s_away.catches));
  p.putBool("away", st.away);
  p.putLong64("changed", st.changedAt);
  p.putLong64("insince", st.inSince);
  p.putUShort("infixes", st.inFixes);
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
      s_serial = p.getULong("serial", 0);
      s_meter.startUtc = (time_t)p.getLong64("start", 0);
      if (p.getBytesLength("catches") == sizeof(s_meter.catches))
        p.getBytes("catches", s_meter.catches, sizeof(s_meter.catches));
      s_meter.distanceM = p.getDouble("dist", 0);
      s_meter.waterS = p.getULong("water", 0);
      s_meter.points = p.getULong("points", 0);
    }
    fence::Home h;
    fence::State st;
    h.set = p.getBool("home", false);
    h.lat = p.getDouble("hlat", 0);
    h.lon = p.getDouble("hlon", 0);
    h.radiusM = p.getUShort("hrad", 0);
    st.away = p.getBool("away", false);
    st.changedAt = p.getLong64("changed", 0);
    st.inSince = p.getLong64("insince", 0);
    st.inFixes = p.getUShort("infixes", 0);
    s_home = h;
    s_base.set = p.getBool("bset", false);
    s_base.atHome = p.getBool("bhome", false);
    s_base.lat = p.getDouble("blat", 0);
    s_base.lon = p.getDouble("blon", 0);
    s_baseNight = p.getULong("bnight", 0);
    s_away.serial = p.getULong("aser", 0);
    s_away.startUtc = (time_t)p.getLong64("astart", 0);
    s_away.nights = p.getUShort("anights", 0);
    if (p.getBytesLength("acatch") == sizeof(s_away.catches)) p.getBytes("acatch", s_away.catches, sizeof(s_away.catches));
    s_away.on = s_away.nights >= 2 && s_base.set && !s_base.atHome;
    s_fence.begin(circle(), st);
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
static void startFresh(uint32_t nowMs, time_t utc) {
  s_serial++;
  s_meter = Meter();
  s_meter.startMs = nowMs;
  s_meter.startUtc = utc;
  s_move.clear();
  s_baseDistanceM = 0;
  s_baseWaterS = 0;
  for (auto& r : s_recent) r.clear();
}

static void checkDay(time_t utc, uint32_t nowMs) {
  if (utc <= 0 || s_fence.home().set) return;  // with a home or a base, trips are time away from it
  uint32_t day = localDay(utc);
  if (day == s_day) return;
  // Just after midnight, crossing into a zone behind goes back to yesterday: the same trip.
  if (day < s_day && localDay(utc + 4 * 3600) == s_day) return;
  if (s_day != 0) startFresh(nowMs, utc);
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

// The logger has stayed put at a spot, on a new night: that's its base now. At
// home it's the home circle and any stay away is over; the same place away as
// last night is another night of the stay; anywhere else starts a new stay.
static void adoptBase(time_t utc, double lat, double lng) {
  s_baseNight = base::night(utc);
  if (s_home.set && movemeter::distanceM(s_home.lat, s_home.lon, lat, lng) <= s_home.radiusM + FENCE_MARGIN_M) {
    s_base = Base();
    s_base.set = true;
    s_base.atHome = true;
    s_away.on = false;
    s_away.nights = 0;
  } else if (s_base.set && !s_base.atHome && s_away.nights > 0 &&
             movemeter::distanceM(s_base.lat, s_base.lon, lat, lng) <= BASE_SAME_PLACE_M) {
    if (s_away.nights < 0xFFFF) s_away.nights++;
    s_away.on = s_away.nights >= 2;
  } else {
    s_base.set = true;
    s_base.atHome = false;
    s_base.lat = lat;
    s_base.lon = lng;
    uint32_t serial = s_away.serial + 1;
    s_away = Away();
    s_away.serial = serial;
    s_away.nights = 1;
    s_away.startUtc = utc;
  }
  s_fence.setHome(circle());
  s_baseChanged = true;
  save();
}

fence::Change onTrackPoint(time_t utc, double lat, double lng, double hdop) {
  checkDay(utc, millis());
  fence::Change change = s_fence.add(utc, lat, lng, hdop);
  if (change == fence::Change::Left) startFresh(millis(), (time_t)s_fence.state().changedAt);
  // Once a night, find the base again (base_spot.h). Back inside the home
  // circle from somewhere else, home is the base straight away, so the trip
  // that drove home ends as usual.
  if (utc > 0) {
    if (s_fence.away() && s_base.set && !s_base.atHome && s_home.set && hdop <= MAX_HDOP &&
        movemeter::distanceM(s_home.lat, s_home.lon, lat, lng) <= s_home.radiusM) {
      s_finder.disarm();
      adoptBase(utc, lat, lng);
    }
    if (!s_finder.armed() && base::night(utc) != s_baseNight) s_finder.arm();
    if (s_finder.add(utc, lat, lng, hdop, s_fence.away() ? BASE_AWAY_STILL_S : BASE_STILL_S))
      adoptBase(utc, s_finder.lat(), s_finder.lon());
  }
  if (counting()) {
    s_meter.points++;
    s_move.add(utc, lat, lng, hdop);
    s_meter.distanceM = s_baseDistanceM + s_move.distanceM();
    s_meter.waterS = s_baseWaterS + s_move.waterS();
  }
  if (change != fence::Change::None || utc - s_lastSaveUtc >= kSaveEveryS || utc < s_lastSaveUtc) {
    s_lastSaveUtc = utc;
    save();
  }
  return change;
}

time_t changedAt() { return (time_t)s_fence.state().changedAt; }

bool hasHome() { return s_fence.home().set; }

bool atHome() { return s_fence.home().set && !s_fence.away(); }

fence::Zone zone() { return s_fence.home().set ? s_fence.zone() : fence::Zone::Away; }

bool baseIsHome() { return !s_base.set || s_base.atHome; }

const Away& away() { return s_away; }

bool takeBaseChange(double& lat, double& lon) {
  if (!s_baseChanged) return false;
  s_baseChanged = false;
  lat = s_base.lat;
  lon = s_base.lon;
  return true;
}

void home(bool& set, double& lat, double& lon, uint16_t& radiusM) {
  const fence::Home& h = s_home;
  set = h.set;
  lat = h.lat;
  lon = h.lon;
  radiusM = h.radiusM;
}

void setHome(bool set, double lat, double lon, uint16_t radiusM) {
  fence::Home h;
  h.set = set;
  h.lat = lat;
  h.lon = lon;
  h.radiusM = radiusM;
  bool wasSet = s_home.set;
  s_home = h;
  s_fence.setHome(circle());
  // Clearing the home (with no base) goes back to trips by day, from today.
  if (wasSet && !set && !s_fence.home().set) s_day = 0;
  save();
}

void onCatch(int b, const CatchRef& ref) {
  if (b < 0 || b >= MAX_ANGLERS) return;
  checkDay(ref.utc, millis());
  s_meter.catches[b]++;
  if (s_away.nights > 0 && !baseIsHome()) s_away.catches[b]++;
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
  if (s_away.nights > 0 && !baseIsHome() && s_away.catches[b] > 0) s_away.catches[b]--;
  save();
}

const Meter& meter() { return s_meter; }

uint32_t serial() { return s_serial; }

void restart(uint32_t nowMs) {
  startFresh(nowMs, clk::isSet() ? clk::now() : 0);
  save();
}

}  // namespace trip
