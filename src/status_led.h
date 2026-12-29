#pragma once
// The board's RGB LED (a WS2812B on GPIO 8) as a status light that pulses
// (fades up and down), made to be read from across the boat. The colour says how
// the GPS is doing and the number of pulses says where the trip is:
//
//   red     a fault: the GPS isn't answering, or the card isn't taking rows
//   yellow  the GPS is answering but has no position
//   white   a position, but a rough one (HDOP over MAX_HDOP): saved, though trips
//           and catches don't use it
//   green   a good position
//
//   one     at home
//   two     the edge of home: past the circle but no trip yet, or just back in it
//   three   on a trip
//
// A group of pulses starts every LED_GROUP_MS. While a phone is connected it's blue
// instead: steady, or blinking twice a second while something is transferred. The screen's border and trip strip use the same colours (ui.cpp).
//
// The LED holds its last colour for as long as it has power, even while the chip
// is in deep sleep or restarting, so off() has to run before switching off.

#include <math.h>
#include <stdint.h>

#include "config.h"
#include "geofence.h"

namespace statusled {

enum class Colour : uint8_t { Off, Red, Yellow, Green, Blue, White };

enum class Gps : uint8_t { Fault, NoFix, Rough, Good };  // Fault: the card's too

struct Pulse {
  Colour colour;
  uint8_t count;      // pulses in a group
};

enum class Phone : uint8_t { None, Connected, Transferring };

// Transferring goes on for a moment after each piece sent, so the light doesn't flicker
// between pieces and even a tiny sync can be seen.
class PhoneState {
 public:
  Phone update(bool connected, bool busy, uint32_t nowMs) {
    if (busy) {
      busyAt_ = nowMs;
      wasBusy_ = true;
    }
    if (!connected || (int32_t)(nowMs - busyAt_) >= LED_TRANSFER_HOLD_MS) wasBusy_ = false;
    return !connected ? Phone::None : wasBusy_ ? Phone::Transferring : Phone::Connected;
  }

 private:
  uint32_t busyAt_ = 0;
  bool wasBusy_ = false;
};

// The blue light's level, 'nowMs' on any clock.
inline uint8_t phoneLevel(Phone phone, uint32_t nowMs) {
  if (phone == Phone::Transferring) return nowMs % LED_BLINK_MS < LED_BLINK_MS / 2 ? LED_LEVEL : 0;
  return phone == Phone::Connected ? LED_LEVEL : 0;
}

inline Gps gpsFor(bool gpsComms, bool cardOk, bool position, bool good) {
  if (!gpsComms || !cardOk) return Gps::Fault;
  if (good) return Gps::Good;
  return position ? Gps::Rough : Gps::NoFix;
}

// What to show (test/test_status_led).
inline Pulse pulseFor(Gps gps, fence::Zone zone) {
  Colour c = gps == Gps::Fault   ? Colour::Red
             : gps == Gps::NoFix ? Colour::Yellow
             : gps == Gps::Rough ? Colour::White
                                 : Colour::Green;
  uint8_t n = zone == fence::Zone::Home ? 1 : zone == fence::Zone::Edge ? 2 : 3;
  return {c, n};
}

// How bright a pulse is 'ms' after it started, 0-LED_LEVEL: a smooth swell and
// fade, squared because the eye sees the bottom of the range as brighter than it is.
inline uint8_t pulseLevel(uint32_t ms) {
  if (ms >= LED_PULSE_MS) return 0;
  float swell = 0.5f - 0.5f * cosf(2.0f * (float)M_PI * ms / LED_PULSE_MS);
  return (uint8_t)(LED_LEVEL * swell * swell + 0.5f);
}

// The same for a whole group, 'ms' after its first pulse started.
inline uint8_t groupLevel(uint32_t ms, uint8_t count) {
  return ms / LED_STEP_MS < count ? pulseLevel(ms % LED_STEP_MS) : 0;
}

// Darkens the LED, then shows red, yellow, white and green in turn once poll() runs, as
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
