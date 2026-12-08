#include "game_rules.h"

#include "daypart.h"

namespace game {

namespace {

struct Info {
  int points;
  const char* name;
  bool atEnd;
};

// Points as in the game design doc. Keep in step with app/lib/core/game.dart.
const Info kInfo[kKindCount] = {
    {25, "FIRST BLOOD", false},     // FirstBlood
    {10, "EARLY BIRD", false},      // EarlyBird
    {10, "GOLDEN HOUR", false},     // GoldenHour
    {10, "NIGHT OWL", false},       // NightOwl
    {25, "HOT STREAK", false},      // HotStreak
    {50, "ON FIRE", false},         // OnFire
    {25, "HAT TRICK", false},       // HatTrick
    {15, "DROUGHT BREAKER", false}, // DroughtBreaker
    {20, "DOUBLE HOOKUP", false},   // DoubleHookup
    {10, "EQUALISER", false},       // Equaliser
    {10, "LEAD CHANGE", false},     // LeadChange
    {25, "EVERYONE SCORES", false}, // EveryoneScores
    {50, "TRIP WINNER", true},      // TripWinner
    {25, "LAST CAST", true},        // LastCast
    {50, "COMEBACK", true},         // Comeback
};

const int64_t kEarlyBirdS = 30 * 60;
const int64_t kGoldenS = 45 * 60;
const int64_t kHotStreakS = 20 * 60;
const int kHotStreakFish = 3;
const int64_t kOnFireS = 45 * 60;
const int kOnFireFish = 5;
const int kHatTrickFish = 3;
const int64_t kDroughtS = 60 * 60;
const int64_t kHookupS = 5 * 60;
const int64_t kEveryoneS = 60 * 60;
const int kComebackDeficit = 3;

struct Out {
  Award* a;
  int max;
  int n = 0;
  void add(Kind k, int angler, int idx) {
    if (n < max) a[n] = Award{k, (uint8_t)angler, (uint16_t)idx};
    n++;
  }
};

}  // namespace

int points(Kind k) { return k < kKindCount ? kInfo[k].points : 0; }
const char* name(Kind k) { return k < kKindCount ? kInfo[k].name : ""; }
bool atTripEnd(Kind k) { return k < kKindCount && kInfo[k].atEnd; }

int score(const Trip& t, Award* outArr, int max) {
  Out out{outArr, max};
  const int na = t.anglers < 1 ? 1 : t.anglers > kMaxAnglers ? kMaxAnglers : t.anglers;

  int counts[kMaxAnglers] = {};
  int maxTrail[kMaxAnglers] = {};
  bool first = true;
  int64_t lastBoatUtc = t.startUtc;
  int runAngler = -1, runLen = 0;
  // Each angler's catch times since their last Hot Streak, and all of them for On Fire.
  int64_t streak[kMaxAnglers][kHotStreakFish] = {};
  int streakN[kMaxAnglers] = {};
  int64_t recent[kMaxAnglers][kOnFireFish] = {};
  int recentN[kMaxAnglers] = {};
  bool onFire[kMaxAnglers] = {};
  bool earlyBird[kMaxAnglers] = {};
  // The latest catch each angler has that a Double Hookup can still pair with.
  int pairable[kMaxAnglers];
  for (int& p : pairable) p = -1;
  bool inFirstHour[kMaxAnglers] = {};
  bool everyone = false;
  int lastIdx = -1;

  for (int i = 0; i < t.count; i++) {
    const Catch& c = t.catches[i];
    if (c.undone || c.angler >= na) continue;
    const int a = c.angler;
    const int64_t u = c.utc;
    lastIdx = i;

    if (first) {
      out.add(FirstBlood, a, i);
      first = false;
    }
    if (t.fromHome && t.startUtc && u && !earlyBird[a] && u >= t.startUtc && u - t.startUtc <= kEarlyBirdS) {
      out.add(EarlyBird, a, i);
      earlyBird[a] = true;
    }
    if (u && c.hasFix) {
      time_t rise = 0, set = 0;
      bool up = false;
      bool golden = false;
      if (daypart::sunTimes((time_t)u, c.lat, c.lon, rise, set, up)) {
        int64_t dr = u - (int64_t)rise, ds = u - (int64_t)set;
        golden = (dr >= -kGoldenS && dr <= kGoldenS) || (ds >= -kGoldenS && ds <= kGoldenS);
      }
      if (golden) out.add(GoldenHour, a, i);
      else if (daypart::at((time_t)u, c.lat, c.lon) == daypart::Part::Night) out.add(NightOwl, a, i);
    }
    if (u && lastBoatUtc && u - lastBoatUtc >= kDroughtS) out.add(DroughtBreaker, a, i);
    if (u) lastBoatUtc = u;

    // Hat Trick: a run of catches by one angler.
    if (a == runAngler) runLen++;
    else runAngler = a, runLen = 1;
    if (runLen == kHatTrickFish) {
      out.add(HatTrick, a, i);
      runLen = 0;
    }

    if (u) {
      // Hot Streak: 3 of this angler's fish (since their last streak) inside 20 min.
      int& sn = streakN[a];
      if (sn == kHotStreakFish) {
        for (int k = 1; k < kHotStreakFish; k++) streak[a][k - 1] = streak[a][k];
        sn--;
      }
      streak[a][sn++] = u;
      if (sn == kHotStreakFish && u - streak[a][0] <= kHotStreakS) {
        out.add(HotStreak, a, i);
        sn = 0;
      }
      // On Fire: 5 of this angler's fish inside 45 min, once a trip.
      int& rn = recentN[a];
      if (rn == kOnFireFish) {
        for (int k = 1; k < kOnFireFish; k++) recent[a][k - 1] = recent[a][k];
        rn--;
      }
      recent[a][rn++] = u;
      if (!onFire[a] && rn == kOnFireFish && u - recent[a][0] <= kOnFireS) {
        out.add(OnFire, a, i);
        onFire[a] = true;
      }
      // Double Hookup: pairs with another angler's unpaired catch from the last 5 min.
      int paired = -1;
      for (int b = 0; b < na; b++) {
        if (b == a || pairable[b] < 0) continue;
        int64_t pu = t.catches[pairable[b]].utc;
        if (pu && u - pu <= kHookupS && u >= pu) {
          paired = b;
          break;
        }
      }
      if (paired >= 0) {
        out.add(DoubleHookup, a, i);
        out.add(DoubleHookup, paired, i);
        pairable[paired] = -1;
        pairable[a] = -1;
      } else {
        pairable[a] = i;
      }
    }

    // The count race.
    int others = 0;
    for (int b = 0; b < na; b++)
      if (b != a && counts[b] > others) others = counts[b];
    int before = counts[a]++;
    if (others > 0 && before < others && counts[a] == others) out.add(Equaliser, a, i);
    if (others > 0 && before <= others && counts[a] > others) out.add(LeadChange, a, i);
    int top = 0;
    for (int b = 0; b < na; b++)
      if (counts[b] > top) top = counts[b];
    for (int b = 0; b < na; b++)
      if (top - counts[b] > maxTrail[b]) maxTrail[b] = top - counts[b];

    // Everyone Scores: the boat's goal for the first hour.
    if (na >= 2 && t.startUtc && u && u >= t.startUtc && u - t.startUtc <= kEveryoneS) inFirstHour[a] = true;
    if (na >= 2 && !everyone) {
      bool all = true;
      for (int b = 0; b < na; b++) all &= inFirstHour[b];
      if (all) {
        everyone = true;
        for (int b = 0; b < na; b++) out.add(EveryoneScores, b, i);
      }
    }
  }

  if (t.over && lastIdx >= 0) {
    int top = 0;
    for (int b = 0; b < na; b++)
      if (counts[b] > top) top = counts[b];
    int winners = 0, winner = -1;
    for (int b = 0; b < na; b++)
      if (counts[b] == top) winners++, winner = b;
    for (int b = 0; b < na; b++)
      if (counts[b] == top) out.add(TripWinner, b, kNoCatch);
    out.add(LastCast, t.catches[lastIdx].angler, kNoCatch);
    if (winners == 1 && maxTrail[winner] >= kComebackDeficit) out.add(Comeback, winner, kNoCatch);
  }
  return out.n;
}

void totals(const Award* a, int n, int out[kMaxAnglers]) {
  for (int i = 0; i < kMaxAnglers; i++) out[i] = 0;
  for (int i = 0; i < n; i++)
    if (a[i].angler < kMaxAnglers) out[a[i].angler] += points(a[i].kind);
}

}  // namespace game
