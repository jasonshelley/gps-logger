// The buttons' gestures (src/inputs.h).
//   pio test -e native -f test_button

#include <unity.h>

#include <initializer_list>

#include "../../src/inputs.h"

void setUp() {}
void tearDown() {}

static ButtonState fresh() {
  ButtonState b(30, 1000);
  b.begin(false, 0);
  return b;
}

static void test_a_press_counts_when_released() {
  ButtonState b = fresh();
  b.level(true, 100);
  b.level(true, 200);
  TEST_ASSERT_TRUE(b.isDown());
  TEST_ASSERT_FALSE(b.takePress());
  b.level(false, 300);
  b.level(false, 340);
  TEST_ASSERT_TRUE(b.takePress());
  TEST_ASSERT_FALSE(b.takePress());
}

// The loop was busy: all it has is the changes and when they came.
static void test_presses_seen_late_all_count() {
  ButtonState b = fresh();
  for (uint32_t t : {1000, 1500, 2300}) {
    b.level(true, t);
    b.level(false, t + 120);
  }
  b.level(false, 9000);
  for (int i = 0; i < 3; i++) TEST_ASSERT_TRUE(b.takePress());
  TEST_ASSERT_FALSE(b.takePress());
  TEST_ASSERT_FALSE(b.takeHold());
}

static void test_bounce_is_one_press() {
  ButtonState b = fresh();
  for (uint32_t t = 100; t < 120; t += 2) b.level(t % 4 == 0, t);
  b.level(true, 121);
  b.level(true, 200);
  for (uint32_t t = 300; t < 320; t += 2) b.level(t % 4 == 0, t);
  b.level(false, 321);
  b.level(false, 400);
  TEST_ASSERT_TRUE(b.takePress());
  TEST_ASSERT_FALSE(b.takePress());
}

static void test_a_glitch_is_nothing() {
  ButtonState b = fresh();
  b.level(true, 100);
  b.level(false, 105);
  b.level(false, 500);
  TEST_ASSERT_FALSE(b.takePress());
}

static void test_a_hold_counts_once_and_is_not_a_press() {
  ButtonState b = fresh();
  b.level(true, 100);
  b.level(true, 900);
  TEST_ASSERT_FALSE(b.takeHold());
  b.level(true, 1100);
  TEST_ASSERT_TRUE(b.takeHold());
  b.level(true, 3000);
  TEST_ASSERT_FALSE(b.takeHold());
  b.level(false, 3100);
  b.level(false, 3200);
  TEST_ASSERT_FALSE(b.takePress());
}

static void test_a_hold_seen_late_is_still_a_hold() {
  ButtonState b = fresh();
  b.level(true, 100);
  b.level(false, 1500);
  b.level(false, 5000);
  TEST_ASSERT_TRUE(b.takeHold());
  TEST_ASSERT_FALSE(b.takePress());
}

static void test_down_since_switch_on_is_ignored() {
  ButtonState b(30, 1000);
  b.begin(true, 0);
  b.level(true, 2000);
  b.level(false, 2100);
  b.level(false, 2200);
  TEST_ASSERT_FALSE(b.takeHold());
  TEST_ASSERT_FALSE(b.takePress());
}

static void test_the_clock_wraps() {
  ButtonState b(30, 1000);
  b.begin(false, 0xFFFFFF00u);
  b.level(true, 0xFFFFFFF0u);
  b.level(false, 0x60);
  b.level(false, 0x200);
  TEST_ASSERT_TRUE(b.takePress());
  TEST_ASSERT_FALSE(b.takeHold());
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_a_press_counts_when_released);
  RUN_TEST(test_presses_seen_late_all_count);
  RUN_TEST(test_bounce_is_one_press);
  RUN_TEST(test_a_glitch_is_nothing);
  RUN_TEST(test_a_hold_counts_once_and_is_not_a_press);
  RUN_TEST(test_a_hold_seen_late_is_still_a_hold);
  RUN_TEST(test_down_since_switch_on_is_ignored);
  RUN_TEST(test_the_clock_wraps);
  return UNITY_END();
}
