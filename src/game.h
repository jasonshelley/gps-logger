#pragma once
// The fishing game on the logger: this session's catches, kept in NVS, and the
// awards worked out from them (game_rules.h, docs/game.md). The list starts
// again whenever the trip meter starts a new session (trip::serial()), and
// survives switch-offs like the session does.

#include <stdint.h>
#include <time.h>

#include "game_rules.h"

namespace play {

// At boot, after trip::begin(): loads this session's catches.
void begin();

// Every GPS fix, for telling drifts apart (game::DriftTracker).
void onTrackPoint(time_t utc, double speedKmh);

// A catch on button 'button' (0-based). 'hasFix' with the position it was made at.
void onCatch(int button, time_t utc, bool hasFix, double lat, double lon);
// The button's latest catch was undone.
void onUndo(int button);

// The awards the latest catch earned for the angler who made it, for the catch
// banner. Returns how many (at most 'max').
int latestCatchAwards(game::Award* out, int max);

struct Standing {
  int anglers = 0;
  int awards[game::kMaxAnglers] = {};           // how many each angler has earned
  int8_t lastKind[game::kMaxAnglers] = {-1, -1, -1, -1};  // their latest award, -1 for none
  // Their latest three awards, newest first; -1 past the ones they have.
  int8_t recent[game::kMaxAnglers][3] = {{-1, -1, -1}, {-1, -1, -1}, {-1, -1, -1}, {-1, -1, -1}};
  // Every award each angler has earned this session, oldest first, for the coins on
  // Catches; past kMaxCoins only the latest kMaxCoins are kept.
  static const int kMaxCoins = 24;
  int8_t coins[game::kMaxAnglers][kMaxCoins] = {};
  uint8_t coinCount[game::kMaxAnglers] = {};
  int64_t lastCatchUtc = 0;  // the latest catch that stands; 0 if none or no clock
  bool over = false;  // the session has ended (back at base): session-end awards are in
};
// The awards now. Cheap: it's worked out again only when something changed.
const Standing& standing();

// The standing for session 's' and its awards (from game::score), as standing()
// works it out. The logger's demo mode (demo.h) scores its made-up session with it.
Standing standingFor(const game::Session& s, const game::Award* awards, int n);

}  // namespace play
