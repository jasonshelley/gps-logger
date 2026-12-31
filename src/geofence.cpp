#include "geofence.h"

#include "move_meter.h"

namespace fence {

void Fence::setHome(const Home& h) {
  home_ = h;
  outSince_ = 0;
  outFixes_ = 0;
  edgeFixes_ = 0;
  state_.inSince = 0;
  state_.inFixes = 0;
}

Change Fence::add(int64_t utc, double lat, double lon, double hdop) {
  if (!home_.set || hdop > MAX_HDOP) return Change::None;
  double d = movemeter::distanceM(home_.lat, home_.lon, lat, lon);
  if (!state_.away) {
    if (d <= home_.radiusM) edgeFixes_ = 0;
    else if (edgeFixes_ < 0xFFFF) edgeFixes_++;
    if (d <= home_.radiusM + FENCE_MARGIN_M) {
      outSince_ = 0;
      outFixes_ = 0;
      return Change::None;
    }
    if (outFixes_ == 0) outSince_ = utc;
    if (outFixes_ < 0xFFFF) outFixes_++;
    if (outFixes_ >= FENCE_LEAVE_FIXES) {
      state_.away = true;
      state_.changedAt = outSince_;
      state_.inSince = 0;
      state_.inFixes = 0;
      outSince_ = 0;
      outFixes_ = 0;
      edgeFixes_ = 0;
      return Change::Left;
    }
    return Change::None;
  }
  if (d > home_.radiusM) {
    state_.inSince = 0;
    state_.inFixes = 0;
    return Change::None;
  }
  if (state_.inSince == 0) {
    state_.inSince = utc;
    state_.inFixes = 0;
  }
  if (state_.inFixes < 0xFFFF) state_.inFixes++;
  if (state_.inFixes >= FENCE_RETURN_FIXES) {
    state_.away = false;
    state_.changedAt = state_.inSince;
    state_.inSince = 0;
    state_.inFixes = 0;
    return Change::Returned;
  }
  return Change::None;
}

}  // namespace fence
