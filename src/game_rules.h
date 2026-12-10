#pragma once
// The fishing game's awards: who earned what in a session, worked out from the
// session's catches alone. Pure maths (no Arduino), so it's tested on the PC
// (test/test_game) and mirrored in the app (app/lib/core/game.dart). Keep the
// two in step: the shared cases in test-data/game_cases.txt run against both.
//
// The game is built only on what the logger records reliably (docs/game.md):
// who pressed, how many, roughly where (a catch is placed on the drift it was
// made on, good to about 50 m) and the boat's track. Nothing depends on the
// exact moment a button was pressed, there are no points, and every award is
// one angler's own (no boat totals).
//
// Everything is worked out again from the whole list each time, so an undo
// (a catch marked undone) takes back whatever that catch earned.

#include <stddef.h>
#include <stdint.h>
#include <time.h>

namespace game {

enum Kind : uint8_t {
  Explorer,       // fish at 3 spots at least 500 m apart in one session
  HotSpot,        // 3 of your fish on one drift (once per drift)
  SessionWinner,  // most fish when the session ends (ties share it)
  kKindCount
};

// "HOT SPOT", for the screen.
const char* name(Kind k);
// Awarded only once the session is over (SessionWinner).
bool atSessionEnd(Kind k);

static const int kMaxAnglers = 4;
static const uint16_t kNoCatch = 0xFFFF;  // an award not tied to one catch
static const double kExplorerM = 500;     // Explorer's spots are at least this far apart
static const int kExplorerSpots = 3;
static const int kHotSpotFish = 3;

struct Catch {
  int64_t utc = 0;    // 0 if the clock wasn't set
  uint8_t angler = 0; // 0-based button
  bool undone = false;
  bool hasFix = false;
  float lat = 0, lon = 0;
  uint16_t drift = 0; // which drift of the session it was made on (DriftTracker)
};

struct Award {
  Kind kind;
  uint8_t angler;
  uint16_t catchIndex;  // the catch that earned it, or kNoCatch (session-end awards)
};

struct Session {
  const Catch* catches = nullptr;
  int count = 0;
  int anglers = 2;   // anglers playing (buttons fitted)
  bool over = false; // the session has ended: award the session-end ones
};

// Works out every award for the session, in the order they were earned
// (session-end awards last). Returns how many there are; at most 'max' are
// written to 'out'.
int score(const Session& s, Award* out, int max);

// Drifts: they fish by drifting, then motor to the next drift. A run of at
// least kMotorS seconds at kMotorKmh or faster is motoring, and the first catch
// after one starts a new drift. A press is placed on its drift, which is as
// precise as the logger can honestly be about where a fish was caught.
static const double kMotorKmh = 6;
static const int64_t kMotorS = 60;

class DriftTracker {
 public:
  // Every track point, with its speed (0 if the GPS gave none).
  void onTrackPoint(int64_t utc, double speedKmh);
  // A catch: returns the drift it's on.
  uint16_t onCatch();
  // Picks up after a restart: 'drift' is the latest catch's drift; the next
  // catch starts a new drift (the logger was off, so the boat probably moved).
  void resume(uint16_t drift);

 private:
  uint16_t drift_ = 0;
  bool moved_ = true;     // motored since the latest catch: the next one starts a drift
  int64_t fastFrom_ = 0;  // when the current fast run began, 0 if not in one
};

// Metres between two points (haversine).
double distanceM(double lat1, double lon1, double lat2, double lon2);

}  // namespace game
