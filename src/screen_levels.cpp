#include "screen_levels.h"

#include <Preferences.h>

#include "config.h"

namespace levels {

static uint8_t s_bright = BACKLIGHT_BRIGHT_PERCENT;
static uint8_t s_dim = BACKLIGHT_DIM_PERCENT;
static bool s_read = false;
static bool s_changed = false, s_dimChanged = false;

static void read() {
  if (s_read) return;
  s_read = true;
  Preferences p;
  if (!p.begin("screen", true)) return;  // never set
  uint8_t b = p.getUChar("bright", s_bright), d = p.getUChar("dim", s_dim);
  p.end();
  if (!valid(b, d)) return;
  s_bright = b;
  s_dim = d;
}

uint8_t bright() {
  read();
  return s_bright;
}

uint8_t dim() {
  read();
  return s_dim;
}

bool set(uint8_t b, uint8_t d) {
  if (!valid(b, d)) return false;
  read();
  if (b == s_bright && d == s_dim) return true;
  s_changed = true;
  s_dimChanged = d != s_dim;
  s_bright = b;
  s_dim = d;
  Preferences p;
  if (p.begin("screen", false)) {
    p.putUChar("bright", b);
    p.putUChar("dim", d);
    p.end();
  }
  return true;
}

bool takeChanged(bool* dimChanged) {
  if (!s_changed) return false;
  s_changed = false;
  *dimChanged = s_dimChanged;
  return true;
}

}  // namespace levels
