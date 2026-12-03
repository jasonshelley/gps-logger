#pragma once
// Battery level and time remaining that work with any pack (docs/battery-poc.md,
// "Battery gauge"). No Arduino code, so the host tests can build it.
//
// Percentage comes from the voltage, through the discharge curve of a Li-ion
// cell at the logger's load (measured on 2026-11-30, scaled so 0% is 3.30 V).
// The shape of that curve is much the same for any Li-ion cell, whatever its
// capacity, so the percentage stays right when the pack is swapped.
//
// Time remaining is learned on the pack that's fitted: how fast the
// percentage falls while the logger runs on it. A recharged or new pack (the
// percentage up by more than kNewPackRisePct since it was last seen) starts
// the learning again. Time spent switched off isn't counted, so a drain while
// off (the GPS before its switch is fitted) doesn't skew the rate.

#include <stdint.h>

namespace gauge {

// 0-100 from the battery voltage in millivolts.
int percentFromMv(uint16_t mv);

static const int kNewPackRisePct = 5;
// An estimate is shown once this much is known about the pack ...
static const float kRoughHours = 0.5f, kRoughDropPct = 2.0f;
// ... and is no longer marked rough once this much is.
static const float kSureHours = 2.0f, kSureDropPct = 5.0f;

// What's kept across switch-offs (in NVS on the logger).
struct Stored {
  float dropPct = 0;   // percentage used while running on this pack
  float hours = 0;     // hours run on this pack
  int8_t lastPct = -1; // the percentage when last seen, -1 if never
};

struct Estimate {
  int percent = 0;
  bool known = false;   // false: still learning, no time to show
  bool rough = true;    // shown with a "~"
  float hoursLeft = 0;
  float learnedHours = 0;  // hours of running the estimate is based on
};

class Gauge {
 public:
  void begin(const Stored& s) { m_total = s; m_running = false; }
  // Each battery reading while running on battery.
  void onBattery(uint16_t mv, uint32_t nowMs);
  // On USB or a charger: ends the run (a charge may follow).
  void offBattery();
  // The totals so far, this run included, to keep across a switch-off.
  Stored snapshot() const;
  Estimate estimate() const;

 private:
  Stored m_total;
  bool m_running = false;
  int m_startPct = 0, m_pct = 0;
  uint32_t m_startMs = 0, m_nowMs = 0;
};

}  // namespace gauge
