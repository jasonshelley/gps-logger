#include "demo.h"

#include <Preferences.h>

#include "anglers.h"
#include "config.h"

namespace demo {

// The demo trip: a morning on Sydney Harbour, leaving home at 5:30 am (AEDT) on
// Sun 8 Nov 2026, with the first two anglers. Minutes after the start and whose
// catch it is. The game's rules give it First Blood, Early Bird, Golden Hour, a
// Hot Streak, a Hat Trick, Double Hookups, an Equaliser, Lead Changes and a
// Drought Breaker.
static const int64_t kStartUtc = 1794076200;  // 2026-11-07 18:30 UTC
static const float kLat = -33.85f, kLon = 151.25f;
struct Planned {
  uint16_t minute;
  uint8_t angler;
};
static const Planned kPlan[] = {
    {8, 0},   {24, 1},  {31, 0},  {40, 0},  {47, 0},  {52, 1},
    {54, 0},  {120, 1}, {128, 1}, {150, 0}, {155, 1}, {170, 0},
};
static const float kDistanceM = 18400;
static const uint32_t kWaterS = 3 * 3600 + 52 * 60;
// A press adds a catch this long after the latest one, so streaks and hookups
// can happen the way they would on the water.
static const int kPressGapS = 4 * 60;

static const int kMaxCatches = 60, kMaxAwards = 120;
static bool s_on = false;
static game::Catch s_catches[kMaxCatches];
static int s_count = 0;
static game::Award s_awards[kMaxAwards];
static int s_awardCount = 0;
static play::Standing s_standing;

static int playing() {
  int n = anglers::count();
  return n > game::kMaxAnglers ? game::kMaxAnglers : n < 1 ? 1 : n;
}

static game::Trip trip() {
  game::Trip t;
  t.catches = s_catches;
  t.count = s_count;
  t.anglers = playing();
  t.startUtc = kStartUtc;
  t.fromHome = true;
  t.over = false;
  return t;
}

static void rescore() {
  game::Trip t = trip();
  s_awardCount = game::score(t, s_awards, kMaxAwards);
  if (s_awardCount > kMaxAwards) s_awardCount = kMaxAwards;
  s_standing = play::standingFor(t, s_awards, s_awardCount);
}

static void addCatch(int64_t utc, int angler) {
  if (s_count >= kMaxCatches) return;
  game::Catch& c = s_catches[s_count++];
  c = game::Catch();
  c.utc = utc;
  c.angler = angler;
  c.hasFix = true;
  c.lat = kLat;
  c.lon = kLon;
}

static void startTrip() {
  s_count = 0;
  int n = playing();
  for (const Planned& p : kPlan)
    if (p.angler < n) addCatch(kStartUtc + p.minute * 60, p.angler);
  rescore();
}

void begin() {
  Preferences p;
  if (p.begin("demo", true)) {
    s_on = p.getBool("on", false);
    p.end();
  }
  startTrip();
}

bool on() { return s_on; }

void set(bool on) {
  if (on && !s_on) startTrip();
  s_on = on;
  Preferences p;
  if (p.begin("demo", false)) {
    p.putBool("on", on);
    p.end();
  }
}

unsigned long catches(int i) {
  unsigned long n = 0;
  for (int k = 0; k < s_count; k++)
    if (s_catches[k].angler == i && !s_catches[k].undone) n++;
  return n;
}

const play::Standing& standing() {
  if (s_standing.anglers != playing()) startTrip();  // the anglers changed
  return s_standing;
}

float distanceM() { return kDistanceM; }
uint32_t waterS() { return kWaterS; }
int64_t startUtc() { return kStartUtc; }
int64_t nowUtc() { return (s_count ? s_catches[s_count - 1].utc : kStartUtc) + 12 * 60; }

void onCatch(int button) {
  if (button < 0 || button >= playing()) return;
  int64_t last = s_count ? s_catches[s_count - 1].utc : kStartUtc;
  addCatch(last + kPressGapS, button);
  rescore();
}

tracklog::UndoResult onUndo(int button) {
  for (int i = s_count - 1; i >= 0; i--) {
    if (s_catches[i].angler == button && !s_catches[i].undone) {
      s_catches[i].undone = true;
      rescore();
      return tracklog::UndoResult::Undone;
    }
  }
  return tracklog::UndoResult::NothingToUndo;
}

int latestCatchAwards(game::Award* out, int max) {
  if (s_count == 0 || s_catches[s_count - 1].undone) return 0;
  int idx = s_count - 1, angler = s_catches[idx].angler, n = 0;
  for (int i = 0; i < s_awardCount && n < max; i++)
    if (s_awards[i].catchIndex == idx && s_awards[i].angler == angler) out[n++] = s_awards[i];
  return n;
}

}  // namespace demo
