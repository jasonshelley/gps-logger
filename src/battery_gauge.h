#pragma once
// Battery level and time remaining that work with any pack (docs/battery-poc.md,
// "Battery gauge"). No Arduino code, so the host tests can build it.
//
// Percentage comes from the voltage, through the discharge curve of a Li-ion
// cell at the logger's load (measured on 2026-11-30 with the screen dim, about
// 50 mA, scaled so 0% is 3.30 V). The shape of that curve is much the same for
// any Li-ion cell, whatever its capacity, so the percentage stays right when
// the pack is swapped.
//
// The voltage also depends on the load: a bright screen (about 135 mA) pulls
// it down, and it bounces back when the screen goes off or the logger is switched
// off. So the gauge only learns from "steady" readings, taken close to the load
// of the curve (the caller decides: screen off and settled), takes the highest
// reading over each minute so a dip doesn't count, and the percentage it shows
// only ever falls on the same pack. A rest that lets the voltage recover never
// makes the percentage, or the time left, go up.
//
// Time remaining is learned on the pack that's fitted: how fast the
// percentage falls while the logger runs on it, at the mix of screen on and off
// it's actually used with. A recharged or new pack starts the learning again:
// the percentage up by more than kChargedRisePct after a charger was seen or
// when it reads nearly full, or by more than kSwappedRisePct otherwise (a pack
// swapped while switched off; a resting cell never recovers that much). Time
// spent switched off isn't counted, so a drain while off doesn't skew the rate.

#include <stdint.h>

namespace gauge {

// 0-100 from the battery voltage in millivolts, rounded and exact.
int percentFromMv(uint16_t mv);
float percentExact(uint16_t mv);

static const float kChargedRisePct = 5;
static const float kSwappedRisePct = 20;
static const float kFullPct = 95;
// Steady readings are gathered this long, and the highest is used.
static const uint32_t kWindowMs = 60000;
// An estimate is shown once this much is known about the pack ...
static const float kRoughHours = 0.5f, kRoughDropPct = 2.0f;
// ... and is no longer marked rough once this much is.
static const float kSureHours = 2.0f, kSureDropPct = 5.0f;

// What's kept across switch-offs (in NVS on the logger).
struct Stored {
  float dropPct = 0;   // percentage used while running on this pack
  float hours = 0;     // hours run on this pack
  float lastPct = -1;  // the percentage when last seen, -1 if never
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
  void begin(const Stored& s);
  // Each battery reading while running on battery. 'steady': taken at the
  // curve's load (screen off and settled); other readings only keep the clock.
  void onBattery(uint16_t mv, uint32_t nowMs, bool steady);
  // On USB or a charger: ends the run, and a rise afterwards is a charge.
  void offBattery();
  // The totals so far, this run included, to keep across a switch-off.
  Stored snapshot() const;
  Estimate estimate() const;

 private:
  void applyReading(float pct, uint32_t nowMs);

  Stored m_total;
  bool m_running = false;     // a steady reading has started this run
  bool m_charged = false;     // a charger or USB was seen since the last run
  float m_startPct = 0, m_pct = 0;
  uint32_t m_startMs = 0, m_nowMs = 0;
  // The minute's highest steady reading.
  bool m_windowOpen = false;
  uint32_t m_windowStartMs = 0;
  float m_windowMax = 0;
  // Before the first steady reading: the latest reading, shown if nothing better.
  float m_rawPct = -1;
};

}  // namespace gauge
