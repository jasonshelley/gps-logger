#pragma once
// The board's RGB LED (a WS2812B on GPIO 8) as a status light that pulses
// (fades up and down). The colour says how the logging is going and the rate
// says whether a trip is being tracked:
//
//   red     no GPS (it isn't answering) or a card error
//   yellow  the GPS is answering but has no good fix
//   green   a good GPS fix
//   blue    Transfer mode, whatever the GPS and card are doing: pulsing while
//           it waits for the phone, steady while the phone is connected
//
// One pulse every LED_TRACKING_MS with a fix and a trip under way, one every
// LED_IDLE_MS for everything else in Logging mode, and one every
// LED_WAITING_MS in Transfer mode. Red, yellow and green follow the same
// rules as the trip strip's line on the screen (ui.cpp, refreshLogger()).
//
// The LED holds its last colour for as long as it has power, even while the chip
// is in deep sleep or restarting, so off() has to run before switching off.

#include <math.h>
#include <stdint.h>

#include "config.h"

namespace statusled {

enum class Colour : uint8_t { Off, Red, Yellow, Green, Blue, White };

struct Pulse {
  Colour colour;
  uint32_t periodMs;  // 0: steady
};

enum class Phone : uint8_t { None, Waiting, Connected };  // None: Logging mode

// What to show (test/test_status_led).
inline Pulse pulseFor(Phone phone, bool gpsComms, bool cardOk, bool fix, bool tracking) {
  if (phone == Phone::Connected) return {Colour::Blue, 0};
  if (phone == Phone::Waiting) return {Colour::Blue, LED_WAITING_MS};
  if (!gpsComms || !cardOk) return {Colour::Red, LED_IDLE_MS};
  if (!fix) return {Colour::Yellow, LED_IDLE_MS};
  return {Colour::Green, (uint32_t)(tracking ? LED_TRACKING_MS : LED_IDLE_MS)};
}

// How bright a pulse is 'ms' after it started, 0-LED_LEVEL: a smooth swell and
// fade, squared because the eye sees the bottom of the range as brighter than it is.
inline uint8_t pulseLevel(uint32_t ms) {
  if (ms >= LED_PULSE_MS) return 0;
  float swell = 0.5f - 0.5f * cosf(2.0f * (float)M_PI * ms / LED_PULSE_MS);
  return (uint8_t)(LED_LEVEL * swell * swell + 0.5f);
}

// Darkens the LED, then shows red, yellow and green in turn once poll() runs, as
// a check that it works and that the colours are the right way round.
void begin();
// Call every loop.
void poll(uint32_t nowMs, Phone phone);
// Dark, for good: before deep sleep or a restart.
void off();

// Bench only (console "led"): hold one colour steady at 'level' (0-255), to
// measure its current. resume() goes back to pulsing.
void hold(Colour c, uint8_t level);
void resume();

}  // namespace statusled
