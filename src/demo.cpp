#include "demo.h"

#include <Preferences.h>

#include "anglers.h"
#include "config.h"
#include "demo_session.h"

namespace demo {

// The demo session: a 4-hour morning on Sydenham Inlet at Bemm River, nine
// drifts and 20 fish for the first two anglers (src/demo_session.h, made by
// tools/make_bemm_sample.py, the same as the app's sample trip). The game's
// rules give it Hot Spots and Explorers.

// A press adds a catch this long after the latest one, on the same drift.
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

static game::Session session() {
  game::Session t;
  t.catches = s_catches;
  t.count = s_count;
  t.anglers = playing();
  t.over = false;
  return t;
}

static void rescore() {
  game::Session t = session();
  s_awardCount = game::score(t, s_awards, kMaxAwards);
  if (s_awardCount > kMaxAwards) s_awardCount = kMaxAwards;
  s_standing = play::standingFor(t, s_awards, s_awardCount);
}

static void addCatch(int64_t utc, int angler, uint16_t drift, float lat, float lon) {
  if (s_count >= kMaxCatches) return;
  game::Catch& c = s_catches[s_count++];
  c = game::Catch();
  c.utc = utc;
  c.angler = angler;
  c.hasFix = true;
  c.lat = lat;
  c.lon = lon;
  c.drift = drift;
}

static void startTrip() {
  s_count = 0;
  int n = playing();
  for (const Planned& p : kPlan)
    if (p.angler < n) addCatch(kStartUtc + p.second, p.angler, p.drift, p.lat, p.lon);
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

void onCatch(int button) {
  if (button < 0 || button >= playing()) return;
  const game::Catch* last = s_count ? &s_catches[s_count - 1] : nullptr;
  if (last) addCatch(last->utc + kPressGapS, button, last->drift, last->lat, last->lon);
  else addCatch(kStartUtc + kPressGapS, button, 1, kPlan[0].lat, kPlan[0].lon);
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
