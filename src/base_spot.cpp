#include "base_spot.h"

#include "move_meter.h"

namespace base {

uint32_t night(time_t utc) {
  time_t t = utc - 4 * 3600;
  struct tm tm;
  localtime_r(&t, &tm);
  return (uint32_t)(tm.tm_year + 1900) * 10000 + (tm.tm_mon + 1) * 100 + tm.tm_mday;
}

bool Finder::add(int64_t utc, double lat, double lon, double hdop, int64_t stillS) {
  if (!armed_ || hdop > MAX_HDOP) return false;
  if (!anchored_ || utc < since_ || movemeter::distanceM(lat_, lon_, lat, lon) > BASE_STILL_M) {
    anchored_ = true;
    since_ = utc;
    lat_ = lat;
    lon_ = lon;
    return false;
  }
  if (utc - since_ < stillS) return false;
  armed_ = false;
  return true;
}

}  // namespace base
