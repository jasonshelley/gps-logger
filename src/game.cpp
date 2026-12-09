#include "game.h"

#include <Arduino.h>
#include <Preferences.h>
#include <string.h>

#include "anglers.h"
#include "trip_meter.h"

namespace play {

// Up to this many catches a trip take part in the game; more still count on the
// tiles, they just earn nothing.
static const int kMaxCatches = 200;
static const int kMaxAwards = 400;

// As kept in NVS.
struct Stored {
  int64_t utc;
  float lat, lon;
  uint8_t angler;
  uint8_t flags;  // bit 0 undone, bit 1 has a fix
  uint8_t pad[2];
};
static_assert(sizeof(Stored) == 24, "Stored changed size: bump the NVS key");

static game::Catch s_catches[kMaxCatches];
static int s_count = 0;
static uint32_t s_serial = 0;
static game::Award s_awards[kMaxAwards];
static int s_awardCount = 0;
static Standing s_standing;
static bool s_dirty = true;
static int s_scoredAnglers = -1;
static bool s_scoredOver = false;
static bool s_scoredFromHome = false;
static int64_t s_scoredStart = 0;

static void save() {
  Preferences p;
  if (!p.begin("game", false)) return;
  p.putULong("trip", s_serial);
  static Stored buf[kMaxCatches];
  for (int i = 0; i < s_count; i++) {
    const game::Catch& c = s_catches[i];
    buf[i] = Stored{c.utc, c.lat, c.lon, c.angler, (uint8_t)((c.undone ? 1 : 0) | (c.hasFix ? 2 : 0)), {0, 0}};
  }
  if (s_count) p.putBytes("catches", buf, s_count * sizeof(Stored));
  else p.remove("catches");
  p.end();
}

static void startOver() {
  s_count = 0;
  s_serial = trip::serial();
  s_dirty = true;
  save();
}

// A new trip clears the list.
static void checkTrip() {
  if (trip::serial() != s_serial) startOver();
}

void begin() {
  Preferences p;
  s_count = 0;
  if (p.begin("game", true)) {
    s_serial = p.getULong("trip", 0xFFFFFFFF);
    size_t len = p.getBytesLength("catches");
    if (len && len % sizeof(Stored) == 0 && len / sizeof(Stored) <= (size_t)kMaxCatches) {
      static Stored buf[kMaxCatches];
      p.getBytes("catches", buf, len);
      s_count = len / sizeof(Stored);
      for (int i = 0; i < s_count; i++) {
        game::Catch& c = s_catches[i];
        c.utc = buf[i].utc;
        c.lat = buf[i].lat;
        c.lon = buf[i].lon;
        c.angler = buf[i].angler;
        c.undone = buf[i].flags & 1;
        c.hasFix = buf[i].flags & 2;
      }
    }
    p.end();
  }
  s_dirty = true;
  checkTrip();
}

void onCatch(int button, time_t utc, bool hasFix, double lat, double lon) {
  checkTrip();
  if (button < 0 || s_count >= kMaxCatches) return;
  game::Catch& c = s_catches[s_count++];
  c = game::Catch();
  c.utc = utc;
  c.angler = button;
  c.hasFix = hasFix;
  c.lat = lat;
  c.lon = lon;
  s_dirty = true;
  save();
}

void onUndo(int button) {
  checkTrip();
  for (int i = s_count - 1; i >= 0; i--) {
    if (s_catches[i].angler == button && !s_catches[i].undone) {
      s_catches[i].undone = true;
      s_dirty = true;
      save();
      return;
    }
  }
}

static void rescore() {
  checkTrip();
  int anglers = anglers::count();
  if (anglers > game::kMaxAnglers) anglers = game::kMaxAnglers;
  bool over = trip::atHome();
  bool fromHome = trip::hasHome();
  int64_t start = trip::meter().startUtc;
  if (!s_dirty && anglers == s_scoredAnglers && over == s_scoredOver && fromHome == s_scoredFromHome &&
      start == s_scoredStart)
    return;
  s_dirty = false;
  s_scoredAnglers = anglers;
  s_scoredOver = over;
  s_scoredFromHome = fromHome;
  s_scoredStart = start;

  game::Trip t;
  t.catches = s_catches;
  t.count = s_count;
  t.anglers = anglers;
  t.startUtc = start;
  t.fromHome = fromHome;
  t.over = over;
  s_awardCount = game::score(t, s_awards, kMaxAwards);
  if (s_awardCount > kMaxAwards) s_awardCount = kMaxAwards;
  s_standing = standingFor(t, s_awards, s_awardCount);
}

Standing standingFor(const game::Trip& t, const game::Award* awards, int n) {
  Standing s;
  s.anglers = t.anglers;
  s.over = t.over;
  game::totals(awards, n, s.points);
  for (int i = 0; i < n; i++) {
    int a = awards[i].angler;
    if (a >= game::kMaxAnglers) continue;
    s.awards[a]++;
    s.lastKind[a] = awards[i].kind;
    s.recent[a][2] = s.recent[a][1];
    s.recent[a][1] = s.recent[a][0];
    s.recent[a][0] = awards[i].kind;
    if (s.coinCount[a] == Standing::kMaxCoins) {  // full: drop the oldest
      memmove(s.coins[a], s.coins[a] + 1, Standing::kMaxCoins - 1);
      s.coinCount[a]--;
    }
    s.coins[a][s.coinCount[a]++] = awards[i].kind;
    s.boatAwards++;
    if (awards[i].kind == game::DoubleHookup) s.hookups++;
  }
  s.hookups /= 2;  // both anglers get one
  for (int a = 0; a < t.anglers && a < game::kMaxAnglers; a++) s.boatPoints += s.points[a];
  for (int i = t.count - 1; i >= 0; i--)
    if (!t.catches[i].undone) {
      s.lastCatchUtc = t.catches[i].utc;
      break;
    }
  return s;
}

int latestCatchAwards(game::Award* out, int max) {
  rescore();
  if (s_count == 0 || s_catches[s_count - 1].undone) return 0;
  int idx = s_count - 1, angler = s_catches[idx].angler, n = 0;
  for (int i = 0; i < s_awardCount && n < max; i++)
    if (s_awards[i].catchIndex == idx && s_awards[i].angler == angler) out[n++] = s_awards[i];
  return n;
}

const Standing& standing() {
  rescore();
  return s_standing;
}

}  // namespace play
