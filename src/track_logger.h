#pragma once
// Turns what happens on the logger into rows in the data streams
// (datalog.h, docs/data-format.md):
//   track   a GPS point whenever the log rule says so (requirements Q6, Q7)
//   events  boot, clock set, mode changes, catches, undos, angler changes
//   power   battery voltage, supply, mode and backlight: every minute, every
//           10 s on a low battery
// It also keeps the screen's trip meter (trip_meter.h) up to date.

#include <stdint.h>

#include "config.h"
#include "gps.h"

namespace tracklog {

// Logs the boot event and starts the first trip. Call after datalog::begin().
void begin(const char* mode);

// Call on every new location in Logging mode. Logs it as a track point, whatever its HDOP.
void onLocation(const GoodFix& fix, uint32_t nowMs);

// Logs a catch for the person on button 'button' (0-based). Returns false if
// the card write failed (the row waits in RAM).
bool logCatch(int button, uint32_t nowMs);

enum class UndoResult { Undone, NothingToUndo, NotSaved };
// Undoes the button's most recent catch this trip: logs an undo row naming it
// (by boot and uptime). The catch row stays. NotSaved: undone, but the card
// write failed (the row waits in RAM).
UndoResult logUndo(int button, uint32_t nowMs);

// Logs a mode change. Entering Transfer mode ends the trip; going back to
// Logging starts a new one.
void logMode(bool transfer, uint32_t nowMs);

// Logs who is on each button now (after the app or the console changed it).
void logAnglers(uint32_t nowMs);

// millis() when the movement rule last confirmed a move; 0 if none since boot.
uint32_t lastMoveMs();

// millis() when a track point last reached the card; 0 if none since boot.
uint32_t lastPointMs();

// Logs any other event, e.g. the migration's summary. 'detail' may not hold commas.
void logEvent(const char* type, const char* detail, uint32_t nowMs);
// A "home" event with the home geofence now set ("lat lon radius_m", or "none").
void logHome(uint32_t nowMs);

// Periodic work in both modes: the clock event once the GPS sets the clock,
// a power row every POWER_LOG_INTERVAL_MS (POWER_LOG_LOW_INTERVAL_MS when low), retrying rows after a card error.
void tick(uint32_t nowMs, bool transfer, uint8_t backlightPct);

}  // namespace tracklog
