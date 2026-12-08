#pragma once
// The fishing game's achievements: who earned what on a trip, worked out from
// the trip's catches alone. Pure maths (no Arduino), so it's tested on the PC
// (test/test_game) and mirrored in the app (app/lib/core/game.dart). Keep the
// two in step: the shared cases in test-data/game_cases.json run against both.
//
// Points are scored only from achievements. The catch count stays the main
// number on the screen; points rank the trip leaderboard.
//
// Everything is worked out again from the whole list each time, so an undo
// (a catch marked undone) takes back whatever that catch earned.

#include <stddef.h>
#include <stdint.h>
#include <time.h>

namespace game {

enum Kind : uint8_t {
  FirstBlood,      // the first fish of the trip
  EarlyBird,       // a fish within 30 min of the trip starting (trips from home only)
  GoldenHour,      // a fish within 45 min of sunrise or sunset
  NightOwl,        // a fish after dark
  HotStreak,       // 3 fish in 20 min (then 3 more for the next one)
  OnFire,          // 5 fish in 45 min, once a trip
  HatTrick,        // 3 in a row with no one else catching between
  DroughtBreaker,  // first fish in the boat after an hour without one
  DoubleHookup,    // two anglers catch within 5 min of each other: both get it
  Equaliser,       // your catch ties you with the leader
  LeadChange,      // your catch puts you in front on your own
  EveryoneScores,  // every angler has a fish within the first hour: all get it
  TripWinner,      // most fish when the trip ends (ties share it)
  LastCast,        // the last fish of the trip
  Comeback,        // win the trip after trailing by 3 or more
  kKindCount
};

// Points for each kind (from the game design doc).
int points(Kind k);
// "FIRST BLOOD", for the screen.
const char* name(Kind k);
// Awarded only once the trip is over (TripWinner, LastCast, Comeback).
bool atTripEnd(Kind k);

static const int kMaxAnglers = 4;
static const uint16_t kNoCatch = 0xFFFF;  // an award not tied to one catch

struct Catch {
  int64_t utc = 0;    // 0 if the clock wasn't set
  uint8_t angler = 0; // 0-based button
  bool undone = false;
  bool hasFix = false;
  float lat = 0, lon = 0;
};

struct Award {
  Kind kind;
  uint8_t angler;
  uint16_t catchIndex;  // the catch that earned it, or kNoCatch (trip-end awards)
};

struct Trip {
  const Catch* catches = nullptr;
  int count = 0;
  int anglers = 2;          // anglers playing (buttons fitted)
  int64_t startUtc = 0;     // when the trip started; 0 if unknown
  bool fromHome = false;    // the trip started by leaving home (EarlyBird counts)
  bool over = false;        // the trip has ended: award the trip-end ones
};

// Works out every award for the trip, in the order they were earned (trip-end
// awards last). Returns how many there are; at most 'max' are written to 'out'.
int score(const Trip& t, Award* out, int max);

// Each angler's points from those awards.
void totals(const Award* a, int n, int out[kMaxAnglers]);

}  // namespace game
