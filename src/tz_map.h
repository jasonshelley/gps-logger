#pragma once
// The time zone at a position, from the map of the world's zones in
// tz_map_data.c (made by tools/make_timezones.py, which describes the format).
// The app reads the same map, so the two always agree.
//
// No Arduino code here, so the native tests build it.

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif
extern const unsigned char tz_map_data[];
#ifdef __cplusplus
}

namespace tzmap {

// The zone at a position: an index into the map's zones. At sea it's the
// nearest zone ashore, so there's always one.
int zoneAt(double lat, double lon);

// "Australia/Sydney". Zones that keep the same time share one name.
const char* name(int zone);

// Its POSIX TZ rule, "AEST-10AEDT,M10.1.0,M4.1.0/3", or null for no such zone.
const char* rule(int zone);

// Which zone the logger is in. The first position settles it; after that it
// changes once kSwitchFixes fixes in a row are in the same other zone, so
// drifting along a border doesn't flick the clock back and forth.
class Chooser {
 public:
  static constexpr int kSwitchFixes = 60;

  // One good fix. True when the zone changed (or was first settled).
  bool add(double lat, double lon);
  int zone() const { return zone_; }  // -1 before the first fix

 private:
  int zone_ = -1;
  int next_ = -1;
  int fixes_ = 0;
};

}  // namespace tzmap
#endif
