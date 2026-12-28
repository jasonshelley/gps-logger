#pragma once
// Bench test build only: steps through power savings, one change at a time. BOOT goes
// to the next step; the screen names it, then goes black.
#include <stdint.h>
namespace bench {
void begin();
void next();                 // BOOT pressed
void stop();                 // BOOT held: back to normal, for Transfer mode and an update
uint8_t dimPercent();        // what the backlight drops to after its time; 0: screen off
bool batching();             // rows for the card are saved up
// The end of each loop: a nap if this step has them and nothing needs the chip, else a delay.
void idle(uint32_t nowMs, bool screenOff, bool anyDown);
}
