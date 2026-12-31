#pragma once
// How bright the screen is: just after a press (bright) and the rest of the time (dim,
// 0 for a black screen). Set from the app and kept in NVS.

#include <stdint.h>

namespace levels {

// The bright level has a floor, so nobody can set a screen they can't read. It's also
// the most the dim level can be, so dim is never the brighter one.
static const uint8_t kFloor = 30;

inline bool valid(uint8_t bright, uint8_t dim) { return bright >= kFloor && bright <= 100 && dim <= kFloor; }

uint8_t bright();  // percent
uint8_t dim();     // percent; 0: the screen goes off

// Saves both. False, and nothing changed, if they aren't valid.
bool set(uint8_t bright, uint8_t dim);
// Once after set() changed something, so the change can be shown. *dimChanged: the dim
// level is the one to show.
bool takeChanged(bool* dimChanged);

}  // namespace levels
