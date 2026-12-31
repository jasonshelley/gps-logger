// The status light's colours, rates and pulse (src/status_led.h).
//   pio test -e native -f test_status_led

#include <unity.h>

#include "config.h"
#include "status_led.h"

using namespace statusled;

void setUp() {}
void tearDown() {}

static void expect(Colour c, uint32_t periodMs, Pulse got) {
  TEST_ASSERT_EQUAL_INT((int)c, (int)got.colour);
  TEST_ASSERT_EQUAL_UINT32(periodMs, got.periodMs);
}

static void test_errors_are_red_and_slow() {
  expect(Colour::Red, 5000, pulseFor(Phone::None, false, true, false, true));
  expect(Colour::Red, 5000, pulseFor(Phone::None, true, false, true, true));  // a card error beats a fix
}

static void test_no_fix_is_yellow_and_slow() {
  expect(Colour::Yellow, 5000, pulseFor(Phone::None, true, true, false, false));
  expect(Colour::Yellow, 5000, pulseFor(Phone::None, true, true, false, true));  // even on a trip
}

static void test_fix_is_green_and_fast_only_when_tracking() {
  expect(Colour::Green, 5000, pulseFor(Phone::None, true, true, true, false));
  expect(Colour::Green, 2000, pulseFor(Phone::None, true, true, true, true));
}

static void test_transfer_is_blue_whatever_else() {
  expect(Colour::Blue, 2000, pulseFor(Phone::Waiting, true, true, true, true));
  expect(Colour::Blue, 2000, pulseFor(Phone::Waiting, false, false, false, false));
  expect(Colour::Blue, 0, pulseFor(Phone::Connected, true, true, true, true));  // 0: steady
  expect(Colour::Blue, 0, pulseFor(Phone::Connected, false, false, false, false));
}

static void test_pulse_swells_and_fades() {
  TEST_ASSERT_EQUAL_UINT8(0, pulseLevel(0));
  TEST_ASSERT_EQUAL_UINT8(LED_LEVEL, pulseLevel(LED_PULSE_MS / 2));
  TEST_ASSERT_EQUAL_UINT8(0, pulseLevel(LED_PULSE_MS));
  TEST_ASSERT_EQUAL_UINT8(0, pulseLevel(LED_PULSE_MS + 1000));
  for (uint32_t ms = 10; ms <= LED_PULSE_MS / 2; ms += 10)
    TEST_ASSERT_TRUE(pulseLevel(ms) >= pulseLevel(ms - 10));
  TEST_ASSERT_TRUE(LED_PULSE_MS < LED_TRACKING_MS);  // dark between pulses
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_errors_are_red_and_slow);
  RUN_TEST(test_no_fix_is_yellow_and_slow);
  RUN_TEST(test_fix_is_green_and_fast_only_when_tracking);
  RUN_TEST(test_transfer_is_blue_whatever_else);
  RUN_TEST(test_pulse_swells_and_fades);
  return UNITY_END();
}
