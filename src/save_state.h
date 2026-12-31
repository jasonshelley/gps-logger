#pragma once
// Is the track being saved right now? The Catches page's trip strip says so when
// it isn't: a trip under way (its light and timer) doesn't mean points are
// reaching the card. No Arduino code: test/test_save_state.

#include <stdint.h>

#include "config.h"

namespace savestate {

enum class State : uint8_t {
  Saving,
  NoFix,  // the GPS answers but has no position
  NoGps,  // the GPS isn't answering
  Card,   // the card isn't taking rows
};

// 'lastPointMs': millis() when a track point last reached the card, 0 if none since boot.
inline State of(bool cardOk, bool gpsComms, uint32_t lastPointMs, uint32_t nowMs) {
  if (!cardOk) return State::Card;
  if (!gpsComms) return State::NoGps;
  // Signed: a point can be saved just after 'nowMs' was read.
  if (!lastPointMs || (int32_t)(nowMs - lastPointMs) >= (int32_t)NOT_SAVING_AFTER_MS) return State::NoFix;
  return State::Saving;
}

// What the strip says in place of the trip's time and distance, or null while it's
// saving. It shows at home too: with no position, nothing says it's still there
// (2026-12-27: a drive with no fix would have said AT HOME all the way).
inline const char* stripText(State s) {
  if (s == State::Card) return "NOT SAVING";
  if (s == State::NoGps) return "NO GPS";
  if (s == State::NoFix) return "NO GPS FIX";
  return nullptr;
}

}  // namespace savestate
