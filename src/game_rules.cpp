#include "game_rules.h"

#include <math.h>

namespace game {

namespace {

struct Info {
  const char* name;
  bool atEnd;
};

// Keep in step with app/lib/core/game.dart.
const Info kInfo[kKindCount] = {
    {"EXPLORER", false},       // Explorer
    {"HOT SPOT", false},       // HotSpot
    {"SESSION WINNER", true},  // SessionWinner
};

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

const char* name(Kind k) { return k < kKindCount ? kInfo[k].name : ""; }
bool atSessionEnd(Kind k) { return k < kKindCount && kInfo[k].atEnd; }

double distanceM(double lat1, double lon1, double lat2, double lon2) {
  const double r = 6371000.0, d = M_PI / 180.0;
  double dLat = (lat2 - lat1) * d, dLon = (lon2 - lon1) * d;
  double h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1 * d) * cos(lat2 * d) * sin(dLon / 2) * sin(dLon / 2);
  return 2 * r * asin(sqrt(h));
}

void DriftTracker::onTrackPoint(int64_t utc, double speedKmh) {
  if (speedKmh < kMotorKmh || !utc) {
    fastFrom_ = 0;
    return;
  }
  if (!fastFrom_) fastFrom_ = utc;
  if (utc - fastFrom_ >= kMotorS) moved_ = true;
}

uint16_t DriftTracker::onCatch() {
  if (moved_) {
    drift_++;
    moved_ = false;
  }
  return drift_;
}

void DriftTracker::resume(uint16_t drift) {
  drift_ = drift;
  moved_ = true;
  fastFrom_ = 0;
}

int score(const Session& s, Award* outArr, int max) {
  Out out{outArr, max};
  const int na = s.anglers < 1 ? 1 : s.anglers > kMaxAnglers ? kMaxAnglers : s.anglers;

  int counts[kMaxAnglers] = {};
  // Explorer: each angler's spots so far (a catch 500 m from all of them is a new one).
  float spotLat[kMaxAnglers][kExplorerSpots], spotLon[kMaxAnglers][kExplorerSpots];
  int spots[kMaxAnglers] = {};
  // Hot Spot: each angler's fish on their current drift.
  int driftOf[kMaxAnglers], onDrift[kMaxAnglers] = {};
  for (int& d : driftOf) d = -1;
  bool any = false;

  for (int i = 0; i < s.count; i++) {
    const Catch& c = s.catches[i];
    if (c.undone || c.angler >= na) continue;
    const int a = c.angler;
    any = true;
    counts[a]++;

    if (c.hasFix && spots[a] < kExplorerSpots) {
      bool fresh = true;
      for (int k = 0; k < spots[a] && fresh; k++)
        if (distanceM(spotLat[a][k], spotLon[a][k], c.lat, c.lon) < kExplorerM) fresh = false;
      if (fresh) {
        spotLat[a][spots[a]] = c.lat;
        spotLon[a][spots[a]] = c.lon;
        if (++spots[a] == kExplorerSpots) out.add(Explorer, a, i);
      }
    }

    if (c.drift != driftOf[a]) driftOf[a] = c.drift, onDrift[a] = 0;
    if (++onDrift[a] == kHotSpotFish) out.add(HotSpot, a, i);
  }

  if (s.over && any) {
    int top = 0;
    for (int b = 0; b < na; b++)
      if (counts[b] > top) top = counts[b];
    for (int b = 0; b < na; b++)
      if (counts[b] == top) out.add(SessionWinner, b, kNoCatch);
  }
  return out.n;
}

}  // namespace game
