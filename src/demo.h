#pragma once
// Demo mode: the logger shows a made-up session instead of the real one, for showing
// it off. The app turns it on and off (docs/ble-protocol.md, SET_DEMO) and the
// logger keeps the setting in NVS until the app changes it.
//
// While it's on, every logger page shows the demo session: its catches, the
// awards the game's own rules give them (game_rules.h), and its distance and
// time on the water. A catch button press adds a catch to the demo trip and a
// hold undoes the angler's latest one, with the usual signs and awards, but
// nothing is written to the card and the real trip and game are untouched. The
// demo trip starts afresh whenever demo mode is turned on and at every boot.

#include <stdint.h>
#include <time.h>

#include "game.h"
#include "track_logger.h"

namespace demo {

// At boot: reads the setting.
void begin();

bool on();
// Turns demo mode on or off and saves it. Turning it on starts the demo trip afresh.
void set(bool on);

// The demo trip's catches for angler 'i' (0-based), undone ones left out.
unsigned long catches(int i);
// Its leaderboard, as play::standing() gives the real one.
const play::Standing& standing();
// Its distance and time on the water, as the trip meter gives the real ones.
float distanceM();
uint32_t waterS();

// A press of angler 'button''s catch button: a catch on the demo trip.
void onCatch(int button);
// A hold: undoes the angler's latest demo catch.
tracklog::UndoResult onUndo(int button);
// The awards the latest demo catch earned, as play::latestCatchAwards does.
int latestCatchAwards(game::Award* out, int max);

}  // namespace demo
