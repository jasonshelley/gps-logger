// The screen's on and off times (src/screen_power.h).
#include <unity.h>

#include "screen_levels.h"
#include "screen_power.h"

using Step = ScreenPower::Step;

void setUp() {}
void tearDown() {}

static void expect(Step want, Step got) { TEST_ASSERT_EQUAL_INT((int)want, (int)got); }

// Lit at 1000 and left alone until it went off.
static ScreenPower wentOff(uint32_t& now) {
  ScreenPower s;
  s.keepOn(1000);
  now = 1000 + SCREEN_ON_MS;
  expect(Step::TurnOff, s.step(now));
  return s;
}

static void test_goes_off_after_its_time() {
  ScreenPower s;
  s.keepOn(1000);
  expect(Step::None, s.step(1000 + SCREEN_ON_MS - 1));
  TEST_ASSERT_TRUE(s.lit());
  expect(Step::TurnOff, s.step(1000 + SCREEN_ON_MS));
  TEST_ASSERT_TRUE(s.off());
  expect(Step::None, s.step(5000 + SCREEN_ON_MS));
}

static void test_press_lights_it_once_the_panel_has_settled() {
  uint32_t now;
  ScreenPower s = wentOff(now);
  s.buttons(true, now += 5000);
  expect(Step::WakePanel, s.step(now));
  TEST_ASSERT_FALSE(s.off());  // drawn to from now ...
  TEST_ASSERT_FALSE(s.lit());  // ... but not lit yet
  expect(Step::None, s.step(now + LCD_WAKE_MS - 1));
  expect(Step::Light, s.step(now + LCD_WAKE_MS));
  TEST_ASSERT_TRUE(s.lit());
}

static void test_press_that_lit_it_does_not_turn_the_page() {
  uint32_t now;
  ScreenPower s = wentOff(now);
  s.buttons(true, now);
  s.step(now);
  s.step(now + 200);
  s.buttons(false, now + 300);
  TEST_ASSERT_FALSE(s.pressTurnsPage());
  s.buttons(true, now + 1000);
  s.buttons(false, now + 1100);
  TEST_ASSERT_TRUE(s.pressTurnsPage());
}

static void test_squashed_button_does_not_keep_it_on() {
  uint32_t now;
  ScreenPower s = wentOff(now);
  s.buttons(true, now);
  s.step(now);
  expect(Step::Light, s.step(now + LCD_WAKE_MS));
  Step last = Step::None;
  for (uint32_t t = now + 200; t <= now + SCREEN_ON_MS; t += 100) {
    s.buttons(true, t);
    Step st = s.step(t);
    if (st != Step::None) last = st;
  }
  expect(Step::TurnOff, last);
  TEST_ASSERT_FALSE(s.pressTurnsPage());
}

static void test_clock_rollover() {
  ScreenPower s;
  s.keepOn(0xFFFFF000u);
  expect(Step::None, s.step(0xFFFFFF00u));
  expect(Step::None, s.step(100));
  expect(Step::TurnOff, s.step(0xFFFFF000u + SCREEN_ON_MS));
}

// Only dimmed: the panel never slept, so it's bright on the next pass.
static void test_press_brightens_a_dim_screen_at_once() {
  uint32_t now;
  ScreenPower s = wentOff(now);
  s.buttons(true, now += 5000);
  expect(Step::WakePanel, s.step(now, 0));
  expect(Step::Light, s.step(now, 0));
}

static void test_levels_that_can_be_set() {
  TEST_ASSERT_TRUE(levels::valid(BACKLIGHT_BRIGHT_PERCENT, BACKLIGHT_DIM_PERCENT));
  TEST_ASSERT_TRUE(levels::valid(100, 0));
  TEST_ASSERT_TRUE(levels::valid(30, 30));
  TEST_ASSERT_FALSE(levels::valid(29, 0));
  TEST_ASSERT_FALSE(levels::valid(101, 0));
  TEST_ASSERT_FALSE(levels::valid(90, 31));
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_goes_off_after_its_time);
  RUN_TEST(test_press_lights_it_once_the_panel_has_settled);
  RUN_TEST(test_press_that_lit_it_does_not_turn_the_page);
  RUN_TEST(test_squashed_button_does_not_keep_it_on);
  RUN_TEST(test_clock_rollover);
  RUN_TEST(test_press_brightens_a_dim_screen_at_once);
  RUN_TEST(test_levels_that_can_be_set);
  return UNITY_END();
}
