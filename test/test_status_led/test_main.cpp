// The status light's colours, rates and pulse (src/status_led.h).
//   pio test -e native -f test_status_led

#include <unity.h>

#include "config.h"
#include "status_led.h"

using namespace statusled;

void setUp() {}
void tearDown() {}

static void expect(Colour c, int count, uint32_t periodMs, Pulse got) {
  TEST_ASSERT_EQUAL_INT((int)c, (int)got.colour);
  TEST_ASSERT_EQUAL_INT(count, got.count);
  TEST_ASSERT_EQUAL_UINT32(periodMs, got.periodMs);
}

static void test_gps_state() {
  TEST_ASSERT_EQUAL_INT((int)Gps::Fault, (int)gpsFor(false, true, false, false));
  TEST_ASSERT_EQUAL_INT((int)Gps::Fault, (int)gpsFor(true, false, true, true));  // a card error beats a fix
  TEST_ASSERT_EQUAL_INT((int)Gps::NoFix, (int)gpsFor(true, true, false, false));
  TEST_ASSERT_EQUAL_INT((int)Gps::Rough, (int)gpsFor(true, true, true, false));
  TEST_ASSERT_EQUAL_INT((int)Gps::Good, (int)gpsFor(true, true, true, true));
}

static void test_colour_is_the_gps_and_count_is_the_trip() {
  const Gps gps[] = {Gps::Fault, Gps::NoFix, Gps::Rough, Gps::Good};
  const Colour colour[] = {Colour::Red, Colour::Yellow, Colour::White, Colour::Green};
  const fence::Zone zone[] = {fence::Zone::Home, fence::Zone::Edge, fence::Zone::Away};
  for (int g = 0; g < 4; g++)
    for (int z = 0; z < 3; z++) expect(colour[g], z + 1, LED_GROUP_MS, pulseFor(Phone::None, gps[g], zone[z]));
}

static void test_transfer_is_blue_whatever_else() {
  expect(Colour::Blue, 1, LED_WAITING_MS, pulseFor(Phone::Waiting, Gps::Good, fence::Zone::Away));
  expect(Colour::Blue, 1, LED_WAITING_MS, pulseFor(Phone::Waiting, Gps::Fault, fence::Zone::Home));
  expect(Colour::Blue, 1, 0, pulseFor(Phone::Connected, Gps::Good, fence::Zone::Away));  // 0: steady
}

static void test_groups_can_be_counted() {
  for (int count = 1; count <= 3; count++) {
    int peaks = 0;
    for (uint32_t ms = 1; ms < LED_GROUP_MS; ms++)
      if (groupLevel(ms, count) == LED_LEVEL && groupLevel(ms - 1, count) < LED_LEVEL) peaks++;
    TEST_ASSERT_EQUAL_INT(count, peaks);
  }
  // Dark between pulses, and for much longer between groups.
  uint32_t gap = LED_STEP_MS - LED_PULSE_MS;
  TEST_ASSERT_TRUE(gap >= 150);
  TEST_ASSERT_TRUE(LED_GROUP_MS - (2 * LED_STEP_MS + LED_PULSE_MS) >= 5 * gap);
}

static void test_pulse_swells_and_fades() {
  TEST_ASSERT_EQUAL_UINT8(0, pulseLevel(0));
  TEST_ASSERT_EQUAL_UINT8(LED_LEVEL, pulseLevel(LED_PULSE_MS / 2));
  TEST_ASSERT_EQUAL_UINT8(0, pulseLevel(LED_PULSE_MS));
  TEST_ASSERT_EQUAL_UINT8(0, pulseLevel(LED_PULSE_MS + 1000));
  for (uint32_t ms = 10; ms <= LED_PULSE_MS / 2; ms += 10)
    TEST_ASSERT_TRUE(pulseLevel(ms) >= pulseLevel(ms - 10));
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_gps_state);
  RUN_TEST(test_colour_is_the_gps_and_count_is_the_trip);
  RUN_TEST(test_groups_can_be_counted);
  RUN_TEST(test_transfer_is_blue_whatever_else);
  RUN_TEST(test_pulse_swells_and_fades);
  return UNITY_END();
}
