#pragma once
// The battery test's day plan (battest.h), with no Arduino code so the host
// tests can build it.
//
// A test day: the logger runs for onMs, with 'presses' simulated button
// presses spread evenly over it (the first half a gap in, the last half a gap
// before the end), then the daily sync, then it sleeps until cycleMs after the
// day started.

#include <stdint.h>

namespace battest {

struct Plan {
  uint32_t onMs;     // logging each day
  uint32_t cycleMs;  // one day: from one start to the next
  uint16_t presses;  // simulated presses each day
};

// How many of the day's presses are due by 'dayMs' into the day (0..presses).
uint16_t pressesDue(const Plan& p, uint32_t dayMs);

// When the next press is due, in ms into the day, or UINT32_MAX after the last.
uint32_t nextPressMs(const Plan& p, uint16_t done);

// How long to sleep when the day's work ended 'dayMs' into the day: the rest
// of the cycle, but never less than kMinSleepMs.
static const uint32_t kMinSleepMs = 60000;
uint32_t sleepMs(const Plan& p, uint32_t dayMs);

// Rough days a full charge lasts, from the gauge falling 'pctUsed' percent
// over 'days' test days. 0 when there's too little to go on.
float daysPerCharge(float pctUsed, float days);

}  // namespace battest
