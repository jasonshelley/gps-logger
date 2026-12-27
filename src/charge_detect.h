#pragma once
// Works out from the battery voltage alone whether the battery is on charge
// (docs/battery-poc.md, "Charging display"). No Arduino code, so the host tests
// can build it.
//
// With a TP4056 board the logger runs from the cells while they charge, so it
// never sees more than about 4.2 V and has no wire to the charger. What it can
// see is a rise. Discharging at one load, the voltage only ever falls; after a
// heavier load it climbs back, but not above where it was. So:
//
//  - The reference is the lowest reading at rest: screen dim, Bluetooth off,
//    and at least kRestMs for the voltage to finish recovering.
//  - Charging: kRiseMv above the reference for kRiseHoldMs, whatever the load
//    is now (a heavier one only pulls the voltage down).
//  - Full: on charge, at kFullMinMv or more, and no longer rising for
//    kFullFlatMin minutes. A charger holds the voltage level while the current
//    tapers off, so level for a moment isn't full yet.
//  - Off charge: the voltage steps down, or it stops rising well below full.
//
// Nothing is claimed that wasn't seen: switched on when already on charge, it
// says so only once the voltage has climbed, and a full battery at rest is
// never called charging or full.

#include <stdint.h>

namespace charge {

enum class State : uint8_t { None, Charging, Full };

static const uint16_t kRiseMv = 25;
static const uint32_t kRiseHoldMs = 30000;
static const uint32_t kRestMs = 180000;
static const int kRefMinutes = 45;      // the reference is the lowest of this many rested minutes
static const uint16_t kDropMv = 20;     // off charge: this far below the highest, at rest ...
static const uint16_t kLoadDropMv = 60; // ... or this much more under a heavier load
static const uint32_t kDropHoldMs = 15000;
static const uint16_t kStillRisingMv = 6;
static const uint16_t kFullMinMv = 4100;
static const uint16_t kFullFlatMin = 60;
static const uint16_t kStallMin = 30;   // level this long below kFullMinMv: not charging

class Detector {
 public:
  // Each battery reading (about one a second). 'steady': screen dim and settled,
  // Bluetooth off. 'sagMv': how far a bright screen pulls this pack down, 0 if unknown.
  void onReading(uint16_t mv, uint32_t nowMs, bool steady, uint16_t sagMv);
  // Something else is known (a supply above any cell): forget it all.
  void reset();
  State state() const { return m_state; }

 private:
  void start(uint16_t mv);
  void stop();
  void endMinute(uint16_t mv, bool rested);
  uint16_t reference() const;

  State m_state = State::None;
  // Steady spell and its current minute.
  bool m_steady = false;
  uint32_t m_steadySinceMs = 0, m_minuteMs = 0;
  uint32_t m_sum = 0, m_n = 0;
  // Rested minutes while not on charge, oldest overwritten.
  uint16_t m_ref[kRefMinutes];
  int m_refCount = 0, m_refNext = 0;
  // A change being timed: a rise while off charge, a drop while on it.
  bool m_changing = false;
  uint32_t m_changeSinceMs = 0;
  // On charge.
  uint16_t m_peak = 0;    // highest seen
  uint16_t m_anchor = 0;  // where the last clear rise got to
  uint16_t m_flatMin = 0; // steady minutes since then
};

}  // namespace charge
