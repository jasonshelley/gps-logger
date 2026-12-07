#include "daypart.h"

#include <math.h>

namespace daypart {

static const double kDeg = M_PI / 180.0;

// The sunrise or sunset time of day, in local mean solar hours (0-24), by the
// almanac method (zenith 90.833 degrees: the sun's top edge, with refraction).
// 'doy' is the day of the year, 1-366. False if it doesn't happen that day.
static bool event(int doy, double lat, double lon, bool rising, double& hours, bool& up) {
  double lngHour = lon / 15.0;
  double t = doy + ((rising ? 6.0 : 18.0) - lngHour) / 24.0;
  double M = 0.9856 * t - 3.289;
  double L = fmod(M + 1.916 * sin(M * kDeg) + 0.020 * sin(2 * M * kDeg) + 282.634 + 720.0, 360.0);
  double RA = fmod(atan(0.91764 * tan(L * kDeg)) / kDeg + 720.0, 360.0);
  RA += floor(L / 90.0) * 90.0 - floor(RA / 90.0) * 90.0;  // into L's quadrant
  RA /= 15.0;
  double sinDec = 0.39782 * sin(L * kDeg);
  double cosDec = cos(asin(sinDec));
  double cosH = (cos(90.833 * kDeg) - sinDec * sin(lat * kDeg)) / (cosDec * cos(lat * kDeg));
  if (cosH > 1) {  // never rises
    up = false;
    return false;
  }
  if (cosH < -1) {  // never sets
    up = true;
    return false;
  }
  double H = (rising ? 360.0 - acos(cosH) / kDeg : acos(cosH) / kDeg) / 15.0;
  double T = H + RA - 0.06571 * t - 6.622;  // local mean time
  hours = fmod(T + 48.0, 24.0);
  return true;
}

bool sunTimes(time_t utc, double lat, double lon, time_t& rise, time_t& set, bool& up) {
  // The local mean solar day containing 'utc', and when its midnight was in UTC.
  long offset = (long)lround(lon / 15.0 * 3600.0);
  time_t local = utc + offset;
  struct tm tm;
  gmtime_r(&local, &tm);
  time_t midnightUtc = local - (tm.tm_hour * 3600 + tm.tm_min * 60 + tm.tm_sec) - offset;
  double hr, hs;
  if (!event(tm.tm_yday + 1, lat, lon, true, hr, up) || !event(tm.tm_yday + 1, lat, lon, false, hs, up)) return false;
  rise = midnightUtc + (time_t)lround(hr * 3600.0);
  set = midnightUtc + (time_t)lround(hs * 3600.0);
  return true;
}

Part at(time_t utc, double lat, double lon) {
  time_t rise, set;
  bool up = true;
  if (!sunTimes(utc, lat, lon, rise, set, up)) return up ? Part::Daytime : Part::Night;
  if (utc < rise - 45 * 60) return Part::Night;
  if (utc < rise + 2 * 3600) return Part::Morning;
  if (utc < set - 75 * 60) return Part::Daytime;
  if (utc < set + 45 * 60) return Part::Evening;
  return Part::Night;
}

}  // namespace daypart
