#pragma once
// Where the logger spent the night: its "base" (docs/game.md, "Sessions and
// trips"). A session is the time away from the base, and nights spent at the
// same base away from home make a trip.
//
// Once a night, the next time the logger isn't out on a session, it looks for
// its base again: the first good fix is a candidate, and once the logger has
// stayed within BASE_STILL_M of it for BASE_STILL_S, that spot is adopted. A
// candidate it moves away from is dropped and the next fix becomes the new
// one, so switching on already out on the water doesn't make the water a base.
// If a session is still under way on a new night (the logger was left on, say
// driving to the cabin), it takes BASE_AWAY_STILL_S without moving instead, so
// a few minutes at anchor isn't mistaken for the night's stop.
// A night runs from 4 am to 4 am local time, so a session past midnight isn't
// cut in two.
//
// No Arduino code here, so the native tests build it.

#include <stdint.h>
#include <time.h>

#include "config.h"

namespace base {

// The night a time belongs to, as yyyymmdd of the local date 4 hours earlier.
uint32_t night(time_t utc);

class Finder {
 public:
  // Start looking (once a night, while no session is under way).
  void arm() {
    armed_ = true;
    anchored_ = false;
  }
  void disarm() { armed_ = false; }
  bool armed() const { return armed_; }

  // One logged fix. True when it adopted a spot (then in lat, lon): the logger
  // has stayed within BASE_STILL_M of it for 'stillS'.
  bool add(int64_t utc, double lat, double lon, double hdop, int64_t stillS = BASE_STILL_S);
  double lat() const { return lat_; }
  double lon() const { return lon_; }

 private:
  bool armed_ = false;
  bool anchored_ = false;
  int64_t since_ = 0;
  double lat_ = 0, lon_ = 0;
};

}  // namespace base
