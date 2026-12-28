#include "battery.h"

#include <Arduino.h>
#include <Preferences.h>

#include "battery_gauge.h"

#include "config.h"

namespace battery {

static uint16_t s_mv = 0;     // smoothed
static uint16_t s_rawMv = 0;  // latest sample set
static uint32_t s_lastSampleMs = 0;
static bool s_sampled = false;

static gauge::Gauge s_gauge;
static uint32_t s_lastSaveMs = 0;
static bool s_onBattery = false;
static charge::Detector s_charge;
static bool s_chargeEnded = false;      // off charge, and still settling ...
static uint32_t s_chargeEndedMs = 0;    // ... since then
static const uint32_t kSaveEveryMs = 10UL * 60 * 1000;

// The load, for the gauge (battery_gauge.h): readings count as steady once the
// screen has been off for BATT_SETTLE_MS, close to the load the discharge curve was
// measured at (a dim screen, about 15 mA more). Each time it goes off also measures how far a bright screen
// pulls the voltage down.
static uint8_t s_backlight = BACKLIGHT_BRIGHT_PERCENT;  // the screen starts bright
static uint32_t s_backlightSinceMs = 0;
static bool s_transfer = false;       // a phone is connected
static uint32_t s_transferSinceMs = 0;  // ... or gone since then
static uint16_t s_mvBright = 0;       // smoothed voltage just before the screen went off, 0 if not usable
static bool s_sagPending = false;     // measure the sag at the first steady reading
static uint16_t s_sagMv = 0;          // bright screen's sag, averaged; 0 until measured
static uint32_t s_lastSteadyMs = 0;   // last steady reading, 0 if none this boot

static void loadGauge() {
  Preferences p;
  gauge::Stored st;
  if (p.begin("gauge", true)) {
    st.dropPct = p.getFloat("drop", 0);
    st.hours = p.getFloat("hours", 0);
    // "lastf" since the steady-load gauge; firmware before it kept a whole number in "last".
    st.lastPct = p.isKey("lastf") ? p.getFloat("lastf", -1) : (float)p.getChar("last", -1);
    p.end();
  }
  s_gauge.begin(st);
}

void save() {
  gauge::Stored st = s_gauge.snapshot();
  Preferences p;
  if (!p.begin("gauge", false)) return;
  p.putFloat("drop", st.dropPct);
  p.putFloat("hours", st.hours);
  p.putFloat("lastf", st.lastPct);
  p.end();
}

void begin() {
  analogReadResolution(12);
  // 11 dB (the same as 12 dB on the C6) is the widest range; the divider puts at most
  // about 2.2 V on the pin. analogReadMilliVolts() applies the chip's own calibration.
  analogSetPinAttenuation(PIN_BATT_ADC, ADC_11db);
  loadGauge();
  poll(millis());
}

static uint16_t sample() {
  uint32_t sum = 0;
  for (int i = 0; i < BATT_SAMPLES; i++) sum += analogReadMilliVolts(PIN_BATT_ADC);
  float pinMv = (float)sum / BATT_SAMPLES;
  float mv = pinMv * BATT_DIVIDER * BATT_CALIBRATION;
  if (mv < 0) mv = 0;
  if (mv > 65535) mv = 65535;
  return (uint16_t)(mv + 0.5f);
}

void poll(uint32_t nowMs) {
  if (s_sampled && nowMs - s_lastSampleMs < BATT_SAMPLE_MS) return;
  s_lastSampleMs = nowMs;
  s_rawMv = sample();
  // Light smoothing, so a backlight change or an SD write doesn't make the display flicker.
  // The first reading, and any jump of more than 300 mV (USB plugged in or out), is taken as is.
  if (!s_sampled || abs((int)s_rawMv - (int)s_mv) > 300) s_mv = s_rawMv;
  else s_mv = (uint16_t)((s_mv * 3 + s_rawMv + 2) / 4);
  s_sampled = true;

  // The gauge follows the smoothed voltage on battery; USB or a charger ends the run.
  Source src = source();
  if (src == Source::Battery) {
    bool off = s_backlight < BACKLIGHT_BRIGHT_PERCENT;
    bool steady = off && !s_transfer && nowMs - s_backlightSinceMs >= BATT_SETTLE_MS &&
                  nowMs - s_transferSinceMs >= BATT_SETTLE_MS;
    const bool settled = steady;
    uint16_t mv = s_mv;
    if (steady && s_sagPending) {
      s_sagPending = false;
      int sag = (int)s_mv - (int)s_mvBright;
      // (On charge, the charger takes up part of the load.)
      if (s_mvBright && sag >= 0 && sag <= 400 && s_charge.state() == charge::State::None)
        s_sagMv = s_sagMv ? (uint16_t)((s_sagMv * 3 + sag + 2) / 4) : (uint16_t)sag;
    }
    // Bright for a long time with no phone (buttons pressed often): the bright reading plus the
    // measured sag stands in, so the gauge doesn't stall.
    if (!steady && !off && !s_transfer && s_sagMv && nowMs - s_backlightSinceMs >= BATT_STEADY_FALLBACK_MS &&
        (!s_lastSteadyMs || nowMs - s_lastSteadyMs >= BATT_STEADY_FALLBACK_MS)) {
      steady = true;
      mv = (uint16_t)(s_mv + s_sagMv);
    }
    // On charge the voltage says more about the charger than the cells: the gauge
    // stops, as on USB, and learns again once they've settled afterwards.
    bool wasCharging = s_charge.state() != charge::State::None;
    s_charge.onReading(s_mv, nowMs, settled, s_sagMv);
    if (s_charge.state() != charge::State::None) {
      s_gauge.offBattery();
      if (!wasCharging) save();
      s_chargeEnded = false;
      s_onBattery = false;
      return;
    }
    if (wasCharging) {
      s_chargeEnded = true;
      s_chargeEndedMs = nowMs;
    }
    if (s_chargeEnded && nowMs - s_chargeEndedMs >= BATT_CHARGE_SETTLE_MS) s_chargeEnded = false;
    if (s_chargeEnded) steady = false;
    if (steady) s_lastSteadyMs = nowMs;
    s_gauge.onBattery(mv, nowMs, steady);
    if (nowMs - s_lastSaveMs >= kSaveEveryMs) {
      s_lastSaveMs = nowMs;
      save();
    }
  } else if (src == Source::External) {
    s_gauge.offBattery();  // a charge may follow
    s_charge.reset();
    s_chargeEnded = false;
    if (s_onBattery) save();
  }
  s_onBattery = src == Source::Battery;
}

Level level() {
  gauge::Estimate e = s_gauge.estimate();
  return Level{e.percent, e.known, e.rough, e.hoursLeft, (uint32_t)(e.learnedHours * 3600.0f + 0.5f)};
}

Source source() {
  if (!s_sampled || s_mv < BATT_MIN_PLAUSIBLE_MV) return Source::Unknown;
  if (s_mv > BATT_EXTERNAL_MV) return Source::External;
  return Source::Battery;
}

charge::State charging() { return source() == Source::Battery ? s_charge.state() : charge::State::None; }

bool onCharger() { return source() == Source::External || charging() == charge::State::Charging; }

void setBacklight(uint8_t percent, uint32_t nowMs) {
  if (percent == s_backlight) return;
  bool wasBright = s_backlight >= BACKLIGHT_BRIGHT_PERCENT;
  bool goingOff = wasBright && percent < BACKLIGHT_BRIGHT_PERCENT;
  // A sag measured only from a bright spell long enough for the smoothing to follow it.
  s_mvBright = goingOff && !s_transfer && nowMs - s_transferSinceMs >= 10000 && nowMs - s_backlightSinceMs >= 10000 ? s_mv : 0;
  s_sagPending = goingOff && s_mvBright;
  s_backlight = percent;
  s_backlightSinceMs = nowMs;
}

void setTransfer(bool on, uint32_t nowMs) {
  if (on == s_transfer) return;
  s_transfer = on;
  s_transferSinceMs = nowMs;
  s_mvBright = 0;  // a sag measured across the change would have Bluetooth's in it
  s_sagPending = false;
}

uint16_t brightSagMv() { return s_sagMv; }

uint16_t millivolts() { return s_mv; }
uint16_t rawMillivolts() { return s_rawMv; }

}  // namespace battery
