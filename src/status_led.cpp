#include "status_led.h"

#include <Arduino.h>

#include "datalog.h"
#include "gps.h"
#include "storage.h"
#include "trip_meter.h"

namespace statusled {

static bool s_held = false;       // the console has the LED
static bool s_stopped = false;    // off() was called
static bool s_pulsing = false;
static bool s_steady = false;     // held on, not pulsing
static Colour s_colour = Colour::Off;
static uint8_t s_count = 1;       // pulses in the group being shown
static uint8_t s_level = 0;       // what the LED is showing of it
static uint32_t s_startedAt = 0;  // when the last group started
static int s_checkStep = 0;       // the start-up colour check: 0-3, then done
static uint32_t s_checkAt = 0;
static const Colour kCheck[] = {Colour::Red, Colour::Yellow, Colour::White, Colour::Green};
static const int kCheckSteps = sizeof(kCheck) / sizeof(kCheck[0]);

static void show(Colour c, uint8_t level) {
  uint8_t r = 0, g = 0, b = 0;
  switch (c) {
    case Colour::Off: break;
    case Colour::Red: r = level; break;
    // The green part is brighter to the eye than the red, so equal parts look lime.
    case Colour::Yellow: r = level; g = (uint16_t)level * 6 / 10; break;
    case Colour::Green: g = level; break;
    case Colour::Blue: b = level; break;
    case Colour::White: r = g = b = level; break;
  }
  rgbLedWriteOrdered(PIN_RGB_LED, LED_ORDER, r, g, b);
}

void begin() {
  show(Colour::Off, 0);
  s_checkStep = 0;
  s_checkAt = 0;
}

void poll(uint32_t nowMs, Phone phone) {
  if (s_held || s_stopped) return;

  if (s_checkStep < kCheckSteps) {
    if (s_checkAt && nowMs - s_checkAt < LED_CHECK_MS) return;
    if (s_checkAt) s_checkStep++;
    s_checkAt = nowMs ? nowMs : 1;
    if (s_checkStep < kCheckSteps) {
      show(kCheck[s_checkStep], LED_LEVEL);
      return;
    }
    show(Colour::Off, 0);
    s_startedAt = nowMs;  // a full gap before the first pulse
    return;
  }

  Gps gps = gpsFor(gpsrx::commsOk(nowMs), storage::mounted() && datalog::lastWriteOk(),
                   gpsrx::hasPosition(nowMs), gpsrx::hasLock(nowMs));
  Pulse p = pulseFor(phone, gps, trip::zone());
  if (!p.periodMs) {
    if (!s_steady) show(p.colour, LED_LEVEL);
    s_steady = true;
    return;
  }
  if (s_steady) {  // the phone has gone: dark, and a full gap before the next pulse
    s_steady = s_pulsing = false;
    s_level = 0;
    s_startedAt = nowMs;
    show(Colour::Off, 0);
    return;
  }

  if (s_pulsing) {
    uint32_t ms = nowMs - s_startedAt;
    uint8_t level = groupLevel(ms, s_count);
    if (level != s_level) show(s_colour, level);
    s_level = level;
    if (ms >= (uint32_t)(s_count - 1) * LED_STEP_MS + LED_PULSE_MS) s_pulsing = false;
    return;
  }
  if (nowMs - s_startedAt < p.periodMs) return;
  // The colour and count are settled for the whole group.
  s_colour = p.colour;
  s_count = p.count;
  s_pulsing = true;
  s_startedAt = nowMs;
}

void off() {
  s_stopped = true;
  show(Colour::Off, 0);
}

void hold(Colour c, uint8_t level) {
  s_held = true;
  show(c, level);
}

uint32_t darkForMs(uint32_t nowMs) {
  if (s_held || s_stopped) return 1000;
  if (s_checkStep < kCheckSteps || s_pulsing || s_steady) return 0;
  int32_t left = (int32_t)(s_startedAt + LED_GROUP_MS - nowMs);
  return left > 0 ? left : 0;
}

void resume() {
  s_held = false;
  s_pulsing = s_steady = false;
  s_level = 0;
  s_checkStep = kCheckSteps;
  s_startedAt = millis();
  show(Colour::Off, 0);
}

}  // namespace statusled
