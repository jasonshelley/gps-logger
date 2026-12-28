#pragma once
// When the screen is on. It comes on for SCREEN_ON_MS after a press or anything else
// worth looking at, then goes "off": dim, or black with the panel asleep too, whichever
// the dim level asks for (screen_levels.h). The status light (status_led.h) carries on. No Arduino code, so the host tests can build it
// (test/test_screen_power).
//
// Coming back on, the panel needs LCD_WAKE_MS to settle. The picture is brought up to
// date in that time, so it's lit with nothing stale on it.

#include <stdint.h>

#include "config.h"

class ScreenPower {
 public:
  enum class Step : uint8_t { None, WakePanel, Light, TurnOff };

  // On from now for SCREEN_ON_MS.
  void keepOn(uint32_t nowMs) { until_ = nowMs + SCREEN_ON_MS; }

  // Every loop: whether any button is down. The screen comes on as one goes down.
  // Only then, so a button squashed in a bag can't hold the screen on.
  void buttons(bool anyDown, uint32_t nowMs) {
    if (anyDown && !wasDown_) {
      litByPress_ = off();
      keepOn(nowMs);
    }
    wasDown_ = anyDown;
  }

  // Whether a press being let go now may turn the page: not if it's what turned the
  // screen on, or if the screen is off.
  bool pressTurnsPage() const { return !litByPress_ && !off(); }

  // Every loop, at the end: what the caller has to do to the screen, if anything.
  // 'wakeMs': how long the panel needs before it's lit, 0 if it was only dim.
  Step step(uint32_t nowMs, uint32_t wakeMs = LCD_WAKE_MS) {
    bool want = (int32_t)(until_ - nowMs) > 0;
    switch (state_) {
      case State::Off:
        if (!want) return Step::None;
        state_ = State::Waking;
        since_ = nowMs;
        return Step::WakePanel;
      case State::Waking:
        if (nowMs - since_ < wakeMs) return Step::None;
        state_ = State::On;
        return Step::Light;
      case State::On:
        if (want) return Step::None;
        state_ = State::Off;
        return Step::TurnOff;
    }
    return Step::None;
  }

  bool off() const { return state_ == State::Off; }  // dim or black
  bool lit() const { return state_ == State::On; }

 private:
  enum class State : uint8_t { On, Waking, Off };
  State state_ = State::On;  // lcdInit() leaves it lit
  uint32_t until_ = 0;
  uint32_t since_ = 0;
  bool wasDown_ = false;
  bool litByPress_ = false;
};
