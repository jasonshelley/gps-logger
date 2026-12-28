#pragma once
// Debounced buttons. All inputs are active low with pull-ups.
//
// Each change of the pin is noted by an interrupt with its time, and update()
// goes through them in order. So a press counts even if it came and went while
// the main loop was busy with the card or the phone.

#include <stdint.h>

// The gestures, from the pin's changes. No Arduino code, so it runs in the host
// tests (test/test_button).
//   press: released before holdMs. Counted on release.
//   hold:  held for holdMs. Counted once, while still held; the release that
//          follows counts nothing.
class ButtonState {
 public:
  ButtonState(uint32_t debounceMs, uint32_t holdMs) : debounceMs_(debounceMs), holdMs_(holdMs) {}

  // A button already down (BOOT held for the bootloader, say) reports nothing
  // until it has been released and pressed again.
  void begin(bool low, uint32_t ms) {
    rawLow_ = stableLow_ = low;
    armed_ = false;
    changedAt_ = ms;
  }

  // The pin's level at 'ms'. Times only go forwards.
  void level(bool low, uint32_t ms) {
    settle(ms);
    if (low == rawLow_) return;
    rawLow_ = low;
    changedAt_ = ms;
  }

  bool takePress() { return take(presses_); }
  bool takeHold() { return take(holds_); }
  bool isDown() const { return stableLow_; }

 private:
  void settle(uint32_t ms) {
    if (rawLow_ != stableLow_ && (int32_t)(ms - changedAt_) >= (int32_t)debounceMs_) {
      if (!rawLow_) checkHold(changedAt_);  // it may have been held long enough before it was let go
      stableLow_ = rawLow_;
      if (stableLow_) {
        armed_ = true;
        held_ = false;
        downAt_ = changedAt_;
      } else if (armed_) {
        if (!held_ && presses_ < 255) presses_++;
        armed_ = false;
      }
    }
    if (rawLow_) checkHold(ms);
  }
  void checkHold(uint32_t ms) {
    if (!stableLow_ || !armed_ || held_ || (int32_t)(ms - downAt_) < (int32_t)holdMs_) return;
    held_ = true;
    if (holds_ < 255) holds_++;
  }
  static bool take(uint8_t& n) {
    if (!n) return false;
    n--;
    return true;
  }

  uint32_t debounceMs_;
  uint32_t holdMs_;
  bool rawLow_ = false;
  bool stableLow_ = false;
  bool armed_ = false;   // went down after begin()
  bool held_ = false;    // this press already counted as a hold
  uint32_t changedAt_ = 0;
  uint32_t downAt_ = 0;
  uint8_t presses_ = 0;
  uint8_t holds_ = 0;
};

class Button {
 public:
  Button(uint8_t pin, uint32_t debounceMs, uint32_t holdMs) : pin_(pin), state_(debounceMs, holdMs) {}
  void begin();
  void update(uint32_t nowMs);
  // True once per short press, after it's released.
  bool takePress() { return state_.takePress(); }
  // True once per hold, as soon as it reaches holdMs.
  bool takeHold() { return state_.takeHold(); }
  // Down right now (debounced).
  bool isDown() const { return state_.isDown(); }

 private:
  static void onChange(void* self);

  // Changes waiting for update(). Only the interrupt moves head_, only update() moves tail_.
  struct Change {
    uint32_t ms;
    bool low;
  };
  static const uint8_t kChanges = 32;
  volatile Change changes_[kChanges];
  volatile uint8_t head_ = 0, tail_ = 0;

  uint8_t pin_;
  ButtonState state_;
};
