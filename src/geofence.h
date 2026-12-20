#pragma once
// The home geofence (docs/metrics.md, "Trips"). A trip is the time the logger
// spends outside a circle round home. It's decided by successive fixes, about
// one a second, so a stray fix can't start or end a trip but a real one shows
// within half a minute:
//   - only fixes with HDOP <= MAX_HDOP count; worse ones are skipped (they
//     neither count nor break a run)
//   - leaving: FENCE_LEAVE_FIXES good fixes in a row more than FENCE_MARGIN_M
//     past the circle's edge. GPS through a window wanders up to about 100 m,
//     so the margin keeps an indoor logger from ever getting there.
//   - getting back: FENCE_RETURN_FIXES good fixes in a row inside the circle.
// Any good fix on the other side starts the run again. The times reported are
// when it really left (the run's first fix) and got back (ditto).
//
// No Arduino code here, so the native tests build it.

#include <stdint.h>

#include "config.h"

namespace fence {

struct Home {
  bool set = false;
  double lat = 0, lon = 0;
  uint16_t radiusM = 0;
};

enum class Change : uint8_t { None, Left, Returned };

// What's kept across switch-offs.
struct State {
  bool away = false;
  int64_t changedAt = 0;  // when it last left or got back (UTC s), 0 if never
  int64_t inSince = 0;    // away, and inside the circle since then (0: not inside; real times are never 0)
  uint16_t inFixes = 0;   // ... for this many good fixes in a row
};

class Fence {
 public:
  void begin(const Home& h, const State& s) {
    home_ = h;
    state_ = s;
    outSince_ = 0;
    outFixes_ = 0;
  }
  // A new home. The trip state carries on: if it's away and the new circle
  // contains it, the trip ends FENCE_RETURN_FIXES fixes later as usual.
  void setHome(const Home& h);
  const Home& home() const { return home_; }
  const State& state() const { return state_; }
  bool away() const { return state_.away; }

  // One logged fix.
  Change add(int64_t utc, double lat, double lon, double hdop);

 private:
  Home home_;
  State state_;
  int64_t outSince_ = 0;    // at home, and past the margin since then (0: not past it) ...
  uint16_t outFixes_ = 0;   // ... for this many good fixes in a row
};

}  // namespace fence
