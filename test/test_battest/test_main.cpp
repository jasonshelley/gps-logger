// Host tests for the battery test's day plan: pio test -e native -f test_battest
#include <unity.h>

#include "battest_plan.h"

using namespace battest;

static const uint32_t H = 3600000UL;
static const Plan kDay{6 * H, 24 * H, 20};

void setUp() {}
void tearDown() {}

static void test_presses_spread_over_the_day() {
  TEST_ASSERT_EQUAL(0, pressesDue(kDay, 0));
  // 20 presses over 6 h: one every 18 min, the first at 9 min.
  TEST_ASSERT_EQUAL(0, pressesDue(kDay, 9 * 60000 - 1));
  TEST_ASSERT_EQUAL(1, pressesDue(kDay, 9 * 60000));
  TEST_ASSERT_EQUAL(1, pressesDue(kDay, 27 * 60000 - 1));
  TEST_ASSERT_EQUAL(2, pressesDue(kDay, 27 * 60000));
  TEST_ASSERT_EQUAL(19, pressesDue(kDay, 6 * H - 9 * 60000 - 1));
  TEST_ASSERT_EQUAL(20, pressesDue(kDay, 6 * H - 9 * 60000));
  TEST_ASSERT_EQUAL(20, pressesDue(kDay, 6 * H));
  TEST_ASSERT_EQUAL(20, pressesDue(kDay, 23 * H));
}

static void test_next_press_matches_due() {
  for (uint16_t k = 0; k < kDay.presses; k++) {
    uint32_t at = nextPressMs(kDay, k);
    TEST_ASSERT_EQUAL(k + 1, pressesDue(kDay, at));
    TEST_ASSERT_EQUAL(k, pressesDue(kDay, at - 1));
  }
  TEST_ASSERT_EQUAL_UINT32(UINT32_MAX, nextPressMs(kDay, 20));
  // Odd sizes round up so the press is due when nextPressMs says.
  Plan odd{1000, 5000, 3};
  for (uint16_t k = 0; k < 3; k++) TEST_ASSERT_EQUAL(k + 1, pressesDue(odd, nextPressMs(odd, k)));
}

static void test_no_presses() {
  Plan none{6 * H, 24 * H, 0};
  TEST_ASSERT_EQUAL(0, pressesDue(none, 3 * H));
  TEST_ASSERT_EQUAL_UINT32(UINT32_MAX, nextPressMs(none, 0));
}

static void test_sleep_fills_the_cycle() {
  TEST_ASSERT_EQUAL_UINT32(18 * H - 10 * 60000, sleepMs(kDay, 6 * H + 10 * 60000));
  TEST_ASSERT_EQUAL_UINT32(kMinSleepMs, sleepMs(kDay, 24 * H - 1000));
  TEST_ASSERT_EQUAL_UINT32(kMinSleepMs, sleepMs(kDay, 30 * H));
}

static void test_days_per_charge() {
  TEST_ASSERT_FLOAT_WITHIN(0.01f, 10.0f, daysPerCharge(50, 5));
  TEST_ASSERT_EQUAL_FLOAT(0, daysPerCharge(0.5f, 3));
  TEST_ASSERT_EQUAL_FLOAT(0, daysPerCharge(20, 0));
}

int main() {
  UNITY_BEGIN();
  RUN_TEST(test_presses_spread_over_the_day);
  RUN_TEST(test_next_press_matches_due);
  RUN_TEST(test_no_presses);
  RUN_TEST(test_sleep_fills_the_cycle);
  RUN_TEST(test_days_per_charge);
  return UNITY_END();
}
