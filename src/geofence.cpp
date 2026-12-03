#include "geofence.h"

#include "move_meter.h"

namespace fence {

void Fence::setHome(const Home& h) {
  home_ = h;
  out_ = false;
  sawMove_ = false;
  state_.inSince = 0;
}

Change Fence::add(int64_t utc, double lat, double lon, double hdop, bool moved) {
  if (!home_.set || hdop > MAX_HDOP) return Change::None;
  double d = movemeter::distanceM(home_.lat, home_.lon, lat, lon);
  if (!state_.away) {
    if (d <= home_.radiusM + FENCE_MARGIN_M) {
      out_ = false;
      sawMove_ = false;
      return Change::None;
    }
    if (!out_ || utc < outSince_) {
      out_ = true;
      outSince_ = utc;
      sawMove_ = false;
    }
    if (moved) sawMove_ = true;
    if (sawMove_ && utc - outSince_ >= FENCE_LEAVE_S) {
      state_.away = true;
      state_.changedAt = outSince_;
      state_.inSince = 0;
      out_ = false;
      sawMove_ = false;
      return Change::Left;
    }
    return Change::None;
  }
  if (d > home_.radiusM) {
    state_.inSince = 0;
    return Change::None;
  }
  if (state_.inSince == 0 || utc < state_.inSince) state_.inSince = utc;
  if (utc - state_.inSince >= FENCE_RETURN_S) {
    state_.away = false;
    state_.changedAt = state_.inSince;
    state_.inSince = 0;
    return Change::Returned;
  }
  return Change::None;
}

}  // namespace fence
