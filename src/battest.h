#pragma once
// Battery test mode: how many days a charge lasts, run unattended.
//
// Each test day the logger runs as usual for BATTEST_ON_HOURS, with
// BATTEST_PRESSES simulated button presses spread over it (each brightens the
// screen, as a real press does), then turns Bluetooth on for the daily sync
// (Transfer mode, until the phone has been gone TRANSFER_IDLE_MS), then sleeps
// until BATTEST_CYCLE_HOURS after the day started and wakes for the next day.
// Auto-off at home is held off while the test runs. When the gauge reads
// BATTEST_STOP_PERCENT or less, the test ends and the logger switches off.
//
// Every step goes in /battest.csv on the card, besides the usual power rows
// every minute; tools/battest_report.py works out the days per charge.
// Started and stopped from the console (battest start|stop). The test is kept
// in NVS, so sleeps, resets and a switch-off by the power button don't end it.

#include <stdint.h>

namespace battest {

enum class Action : uint8_t {
  None,
  Press,      // brighten the screen, as a button press does
  StartSync,  // go to Transfer mode for the daily sync
};

// After the card, the logs and the screen are started. Starts the next test
// day if the logger slept at the end of the last one.
void begin(uint32_t nowMs);

bool active();

// Call every loop. May switch the logger off (the day's sleep, or the end of
// the test) and not return.
Action poll(uint32_t nowMs, bool transferMode, bool phoneConnected);

// Starts a test (day 1 starts now). False if one is already running or the
// numbers are out of range.
bool start(float onHours, uint16_t presses, float cycleHours, uint8_t stopPercent, uint32_t nowMs);
// Ends the test now (the logger carries on as usual).
void stop(const char* why, uint32_t nowMs);

// The console's 'battest'.
void printStatus(uint32_t nowMs);

}  // namespace battest
