#pragma once
// The fishing game on the logger: this trip's catches, kept in NVS, and the
// achievements and points worked out from them (game_rules.h, docs/game.md).
// The list starts again whenever the trip meter starts a new trip
// (trip::serial()), and survives switch-offs like the trip does.

#include <stdint.h>
#include <time.h>

#include "game_rules.h"

namespace play {

// At boot, after trip::begin(): loads this trip's catches.
void begin();

// A catch on button 'button' (0-based). 'hasFix' with the position it was made at.
void onCatch(int button, time_t utc, bool hasFix, double lat, double lon);
// The button's latest catch was undone.
void onUndo(int button);

// The awards the latest catch earned for the angler who made it, for the catch
// banner. Returns how many (at most 'max').
int latestCatchAwards(game::Award* out, int max);

struct Standing {
  int anglers = 0;
  int points[game::kMaxAnglers] = {};
  int awards[game::kMaxAnglers] = {};           // how many each angler has earned
  int8_t lastKind[game::kMaxAnglers] = {-1, -1, -1, -1};  // their latest award, -1 for none
  // Their latest three awards, newest first; -1 past the ones they have.
  int8_t recent[game::kMaxAnglers][3] = {{-1, -1, -1}, {-1, -1, -1}, {-1, -1, -1}, {-1, -1, -1}};
  int boatPoints = 0;
  int boatAwards = 0;
  int hookups = 0;           // Double Hookups (each counted once, not per angler)
  int64_t lastCatchUtc = 0;  // the boat's latest catch that stands; 0 if none or no clock
  bool over = false;  // the trip has ended (back home): trip-end awards are in
};
// The leaderboard now. Cheap: it's worked out again only when something changed.
const Standing& standing();

}  // namespace play
