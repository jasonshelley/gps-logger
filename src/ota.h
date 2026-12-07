#pragma once
// Firmware updates over Bluetooth, and the safety net around them.
// Protocol: docs/ble-protocol.md (Firmware updates). Design: docs/releases.md.
//
// The flash has two 3 MB app slots (partitions_ota.csv). An update is written
// to the slot that isn't running, checked (SHA-256 + ECDSA P-256 signature from
// the GitHub build, and a build number newer than the running one), and only
// then made the boot slot. The new firmware starts "on trial": it must pass a
// self-test (SD card mounted, GPS talking) within OTA_SELFTEST_MS of starting,
// in at most OTA_MAX_TRIAL_BOOTS starts, or the logger goes back to the old slot.

#include <stddef.h>
#include <stdint.h>

namespace ota {

// Last update's outcome, as FW_INFO reports it.
enum Result : uint8_t {
  RESULT_NONE = 0,         // no update since this was recorded
  RESULT_UPDATED = 1,      // the new firmware passed its self-test
  RESULT_ROLLED_BACK = 2,  // it didn't, and the old firmware is running again
  RESULT_ON_TRIAL = 3,     // running new firmware that hasn't passed yet
};

// Error codes sent to the phone (ble-protocol.md); 0 = no error.
enum Error : uint8_t {
  OK = 0,
  ERR_BATTERY = 20,      // battery too low and not on USB
  ERR_TOO_BIG = 21,
  ERR_NOT_NEWER = 22,    // same or older build, and the phone didn't ask for older
  ERR_OFFSET = 23,       // data out of order, or past the announced size
  ERR_FLASH = 24,        // writing the slot failed
  ERR_SIGNATURE = 25,    // signature doesn't match the image and build
  ERR_IMAGE = 26,        // the bytes aren't a valid ESP32-C6 app
  ERR_NO_KEY = 27,       // this firmware has no public key: updates are off
  ERR_NOT_STARTED = 28,  // DATA or END without BEGIN
  ERR_SHORT = 29,        // END before every byte arrived
};

// First thing in setup(), after power::checkWake(), so a firmware that crashes
// during start-up still gets counted: counts trial starts (rolling
// back after too many), and handles the manual slot switch (both catch
// buttons held while turning on).
void bootCheck();
// After tracklog::begin(): writes the reason for a rollback to the events stream.
void logBoot();
// Every loop pass: decides the trial once OTA_SELFTEST_MS has passed.
void selfTest(uint32_t nowMs);

// ---- The receiver, driven by ble_transfer ----
Error begin(uint32_t size, uint32_t build, bool allowOlder);
Error write(uint32_t offset, const uint8_t* data, size_t len);
// Checks the hash, signature and image, then makes the new slot the boot slot.
// The caller restarts the chip after telling the phone.
Error finish(const uint8_t* sig, size_t sigLen);
void abort();
bool active();
uint32_t received();
uint32_t size();
uint32_t incomingBuild();  // the build being received (from OTA_BEGIN)

// ---- For FW_INFO ----
uint32_t runningBuild();   // FW_BUILD: 0 for a build made by hand
uint32_t maxSize();        // bytes the other slot holds
uint8_t runningSlot();     // 0 or 1
Result lastResult();
bool keyReady();

// Short text for logs and the screen, e.g. "Update failed: signature".
const char* errorText(Error e);

}  // namespace ota
