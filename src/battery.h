#pragma once
// Battery voltage, read through a 100k/100k divider from the board's 5V pin to
// PIN_BATT_ADC (docs/battery-poc.md). On battery power the 5V pin is the cell
// voltage; on USB or a charger's output it's that supply's voltage instead.

#include <stdint.h>

#include "charge_detect.h"

namespace battery {

enum class Source : uint8_t {
  Unknown,  // no reading yet, or nothing plausible (divider not fitted)
  Battery,  // a single Li-ion cell: 2.5-4.35 V
  External  // above any cell: USB on the board, or the bq24074 on charge
};

void begin();
// Samples every BATT_SAMPLE_MS. Cheap to call every loop.
void poll(uint32_t nowMs);

Source source();
// On battery: whether the cells are on charge, told from the voltage alone
// (charge_detect.h). Always None on an External source.
charge::State charging();
// Nothing to save the battery for: an external supply, or the cells charging.
// Not once they're full.
bool onCharger();
// Smoothed voltage at the 5V pin, in millivolts. 0 until the first reading.
uint16_t millivolts();
// The latest raw (unsmoothed) reading, for the console.
uint16_t rawMillivolts();

// The screen's backlight changed (it's the biggest load that changes). The gauge
// only learns from readings with the screen off and settled; see battery_gauge.h.
void setBacklight(uint8_t percent, uint32_t nowMs);
// Transfer mode came on or went off. Bluetooth pulls the voltage down as a bright
// screen does, so the gauge learns nothing until it's off and things have settled.
void setTransfer(bool on, uint32_t nowMs);
// How far a bright screen pulls the voltage down, in millivolts, measured each
// time it goes off. 0 until measured. On the console, as a check on the pack.
uint16_t brightSagMv();

// The pack's level and learned time remaining (battery_gauge.h). Updated by
// poll(); kept in NVS every few minutes and by save().
struct Level {
  int percent;         // 0-100, from the voltage
  bool known;          // a time remaining has been learned
  bool rough;          // ... but only roughly so far
  float hoursLeft;
  uint32_t runSeconds; // time run on this pack since it was charged or fitted
};
Level level();
// Keep the gauge's learning now (before switching off).
void save();

}  // namespace battery
