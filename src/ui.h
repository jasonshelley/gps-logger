#pragma once
// The logger's screen, and the one a firmware update shows.
// Call only from the main loop task.

#include <stdint.h>

#include "track_logger.h"

namespace ui {

void begin();

// Logger screen: two pages (Catches and Details; see ui.cpp).
// 'slow' is unused: everything is cheap to refresh, since unchanged text isn't redrawn.
void refreshLogger(uint32_t nowMs, bool slow);
// The catch banner: the angler's new count for CATCH_BANNER_MS (angler is 0-based).
void showCatch(int angler, bool savedOk, uint32_t nowMs);
// The same banner after a hold: undone, nothing to undo, or not saved.
void showUndo(int angler, tracklog::UndoResult r, uint32_t nowMs);
// The anglers changed: rebuilds the catches card.
void anglersChanged();
// Moves the catch tiles' waves and bubbles, about 15 times a second, while 'bright'
// and Catches is showing. Call every loop pass; cheap when idle.
void animate(uint32_t nowMs, bool bright);
// The other logger page: Catches > Details > Catches. Details goes back to
// Catches by itself after PAGE_TIMEOUT_MS.
void nextPage(uint32_t nowMs);

// Demo mode was turned on or off (demo.h): back to Catches with the other numbers.
// While it's on, the top bar says DEMO instead of the time.
void demoChanged();

// Shows the firmware screen while an update comes in, until the restart, and for a
// while after one fails. True while it's showing.
bool refreshFirmware(uint32_t nowMs);

// A full-screen notice over either screen (switching off, the auto-off
// warning, a flat battery). 'line2' may be empty. hideNotice() removes it.
void showNotice(const char* line1, const char* line2);
void hideNotice();

}  // namespace ui
