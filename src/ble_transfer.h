#pragma once
// Bluetooth LE sync with the phone app. Protocol: docs/ble-protocol.md (v6).
// On the whole time the logger is, and it goes on recording while a phone syncs.
//
// NimBLE callbacks only queue requests; all SD access and notifications
// happen in loop(), on the main task.

#include <stdint.h>

namespace bletx {

struct Status {
  bool advertising = false;
  bool connected = false;
  bool sending = false;  // a piece is on its way: run the loop fast
};

// Turns Bluetooth on (first call) and starts advertising.
void start();
// Stops any transfer, disconnects the phone and stops advertising.
void stop();
// Call every loop pass.
void loop(uint32_t nowMs);

const Status& status();

// A firmware update, for its own screen (ui.cpp). Separate from Status, which
// is the sync.
struct FwStatus {
  enum Phase : uint8_t { Idle, Receiving, Installed, Failed } phase = Idle;
  uint32_t toBuild = 0;      // the build being installed
  uint32_t received = 0, size = 0;
  uint32_t endedMs = 0;      // when it was installed, failed or was cancelled
  char msg[48] = "";         // "Restarting", "Update failed: signature", ...
};
const FwStatus& fwStatus();

// A firmware update is coming in (the loop should run fast).
bool updating();
// The new firmware is installed and the phone has been told: restart now.
bool restartDue(uint32_t nowMs);

// True once after the phone changed the anglers (SET_ANGLER). The caller logs
// the change and updates the screen.
bool anglersChanged();

}  // namespace bletx
