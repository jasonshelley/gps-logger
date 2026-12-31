#pragma once
// The GPS module's switchable features (docs/gps-module.md): "At sea" mode,
// SouthPAN corrections and power save. The module forgets them when its power is
// cut, so they're set again each time it starts.
//
// Each setting is read, changed only if it isn't as wanted, and read back, so
// "Ok" means the chip itself reports it. With everything off a factory-fresh
// module is only read, never written. No Arduino code: the native tests run this
// against a pretend GPS (test/test_gps_config).

#include <stddef.h>
#include <stdint.h>

#include "ubx.h"

namespace gpscfg {

enum : uint8_t {
  kSea = 1,        // CFG-NAV5 platform model "at sea"
  kSouthPan = 2,   // CFG-SBAS: SouthPAN (PRN 122)
  kPowerSave = 4,  // CFG-PM2 and CFG-RXM: cyclic tracking
  kAll = 7,
};

// Power save can't download the corrections, so the two can't both be on.
inline bool valid(uint8_t flags) {
  return (flags & ~kAll) == 0 && (flags & (kSouthPan | kPowerSave)) != (kSouthPan | kPowerSave);
}

// The numbers are on the wire (docs/ble-protocol.md, GPS).
enum class State : uint8_t {
  Unknown = 0,   // the GPS is off
  Checking = 1,
  Ok = 2,        // the chip reports the setting as wanted (on or off)
  Refused = 3,   // it answered, but doesn't have or won't take the setting
  NoAnswer = 4,  // nothing back: the wire to the GPS's RX, or not a u-blox
};
const char* stateName(State s);

class Configurator {
 public:
  using Write = void (*)(const uint8_t* data, size_t len);
  explicit Configurator(Write w) : write_(w) {}

  void start(uint8_t flags, uint32_t nowMs);
  void stop();  // the GPS is being switched off
  void poll(uint32_t nowMs);
  void onMessage(const ubx::Message& m, uint32_t nowMs);

  bool busy() const { return phase_ != Phase::Idle; }
  // Once after each start(), when every setting has its answer.
  bool takeSettled();

  State sea() const { return sea_; }
  State southPan() const { return southPan_; }
  State powerSave() const { return powerSave_; }
  // MON-VER's hardware version ("00070000" is a u-blox 7) and software version, "" until known.
  const char* hardware() const { return hw_; }
  const char* software() const { return sw_; }

 private:
  enum class Step : uint8_t { Version, Sea, SouthPan, PowerTiming, PowerMode, End };
  enum class Phase : uint8_t { Idle, Read, Write, Verify };

  void go(Step s, uint32_t nowMs);
  void next(uint32_t nowMs);
  void finish(State s, uint32_t nowMs);
  void send(uint32_t nowMs);
  bool asWanted(const ubx::Message& m) const;
  void change(ubx::Message& m) const;

  Write write_;
  uint8_t flags_ = 0;
  Step step_ = Step::End;
  Phase phase_ = Phase::Idle;
  uint8_t tries_ = 0;
  uint32_t sentMs_ = 0;
  bool settled_ = false;
  State sea_ = State::Unknown, southPan_ = State::Unknown, powerSave_ = State::Unknown;
  char hw_[11] = "", sw_[31] = "";
  ubx::Message out_;  // the changed setting being written
};

}  // namespace gpscfg
