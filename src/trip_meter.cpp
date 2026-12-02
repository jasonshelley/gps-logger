#include "trip_meter.h"

#include <vector>

#include "move_meter.h"

namespace trip {

static Meter s_meter;
static movemeter::Meter s_move;

// Each button's recent catches this trip, oldest first, for undo. Only the last
// kRecentMax are kept; older catches still count but can't be undone.
static const size_t kRecentMax = 50;
static std::vector<CatchRef> s_recent[MAX_ANGLERS];

void start(uint32_t nowMs, time_t nowUtc) {
  s_meter = Meter();
  s_meter.startMs = nowMs;
  s_meter.startUtc = nowUtc;
  s_move.clear();
  for (auto& r : s_recent) r.clear();
}

void clockSet(time_t nowUtc, uint32_t nowMs) {
  if (s_meter.startUtc == 0) s_meter.startUtc = nowUtc - (time_t)((nowMs - s_meter.startMs) / 1000);
}

void onTrackPoint(time_t utc, double lat, double lng, double hdop) {
  s_meter.points++;
  s_move.add(utc, lat, lng, hdop);
  s_meter.distanceM = s_move.distanceM();
  s_meter.waterS = s_move.waterS();
}

void onCatch(int b, const CatchRef& ref) {
  if (b < 0 || b >= MAX_ANGLERS) return;
  s_meter.catches[b]++;
  s_recent[b].push_back(ref);
  if (s_recent[b].size() > kRecentMax) s_recent[b].erase(s_recent[b].begin());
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
}

const Meter& meter() { return s_meter; }

}  // namespace trip
