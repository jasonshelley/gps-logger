#pragma once
// The home geofence (docs/metrics.md, "Trips"). A trip is the time the logger
// spends outside a circle round home. GPS error indoors (up to 100 m through a
// window) mustn't start a trip, so leaving needs all of:
//   - only fixes with HDOP <= MAX_HDOP count (worse ones are ignored)
//   - the position more than FENCE_MARGIN_M past the circle's edge ...
//   - ... on every good fix for FENCE_LEAVE_S
//   - and the movement rule (move_meter.h) counting a real move meanwhile.
// The trip ends once every good fix has been inside the circle for
// FENCE_RETURN_S. The times reported are when it really left (the first fix
// outside) and when it really got back (the first fix inside).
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
};

class Fence {
 public:
  void begin(const Home& h, const State& s) {
    home_ = h;
    state_ = s;
    out_ = false;
    sawMove_ = false;
  }
  // A new home. The trip state carries on: if it's away and the new circle
  // contains it, the trip ends FENCE_RETURN_S later as usual.
  void setHome(const Home& h);
  const Home& home() const { return home_; }
  const State& state() const { return state_; }
  bool away() const { return state_.away; }

  // One logged fix. 'moved' is true if the movement rule counted a move at it.
  Change add(int64_t utc, double lat, double lon, double hdop, bool moved);

 private:
  Home home_;
  State state_;
  bool out_ = false;      // at home, and past the margin ...
  int64_t outSince_ = 0;  // ... since then
  bool sawMove_ = false;  // a move was counted since outSince_
};

}  // namespace fence
