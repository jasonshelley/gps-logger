#pragma once
// Soft power-off (docs/battery-poc.md, "Soft power-off").
//
// Off means: the GPS cut by its transistor switch, the screen asleep with the backlight
// off, Bluetooth stopped, and the chip in deep sleep. The power button
// or either catch button wakes it (held POWER_ON_HOLD_MS, with a bar on the
// screen while it's held); plugging in the battery starts it as usual.
// Waking from deep sleep is a full restart, so "on" is just setup() again.

#include <stdint.h>

namespace power {

// Call first thing in setup(), before anything else is started. After a wake
// by a button, goes straight back to sleep unless a button is still held
// POWER_ON_HOLD_MS later. Starts the screen (lcdInit) to show the bar.
void checkWake();

// True when this start was a button turning the logger on (not the
// battery being plugged in, a reset or a crash).
bool wokeByButton();

// True when this start was the end of a sleepFor() (the battery test's night).
bool wokeByTimer();

// Switches off: logs a "power_off" event with 'why' (no commas), shows
// "Switching off", powers down the GPS, Bluetooth and screen, waits for the
// power button to be released, and sleeps. Never returns.
[[noreturn]] void off(const char* why);

// The same as off(), but wakes by itself after 'ms' (a full restart, with
// wokeByTimer() true). A button still turns it on before then. For the
// battery test (battest.h).
[[noreturn]] void sleepFor(uint32_t ms, const char* why);

}  // namespace power
