#include "tz_map.h"

#include <string.h>

namespace tzmap {

static const uint32_t kZoneBit = 0x800000;

static uint32_t u32(const unsigned char* p) {
  return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

int zoneAt(double lat, double lon) {
  const unsigned char* nodes = tz_map_data + u32(tz_map_data + 12);
  uint32_t v = u32(tz_map_data + 8) - 1;  // the last node is the whole square
  double top = 180, left = -180, size = 360;
  while (!(v & kZoneBit)) {
    size /= 2;
    int q = 0;
    if (lat <= top - size) {
      q += 2;
      top -= size;
    }
    if (lon >= left + size) {
      q += 1;
      left += size;
    }
    const unsigned char* p = nodes + v * 12 + q * 3;
    v = p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16;
  }
  return (int)(v & ~kZoneBit);
}

// The zone table is name, NUL, rule, NUL for each zone in turn.
static const char* text(int n) {
  const char* p = (const char*)tz_map_data + 16;
  while (n-- > 0) p += strlen(p) + 1;
  return p;
}

static bool known(int zone) { return zone >= 0 && zone < tz_map_data[4]; }

const char* name(int zone) { return known(zone) ? text(zone * 2) : nullptr; }

const char* rule(int zone) { return known(zone) ? text(zone * 2 + 1) : nullptr; }

bool Chooser::add(double lat, double lon) {
  int z = zoneAt(lat, lon);
  if (z == zone_) {
    fixes_ = 0;
    return false;
  }
  fixes_ = z == next_ ? fixes_ + 1 : 1;
  next_ = z;
  if (zone_ >= 0 && fixes_ < kSwitchFixes) return false;
  zone_ = z;
  fixes_ = 0;
  return true;
}

}  // namespace tzmap
