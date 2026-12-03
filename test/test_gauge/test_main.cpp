// Native unit tests for the battery gauge (src/battery_gauge.cpp).
//   pio test -e native -f test_gauge

#include <unity.h>

#include "battery_gauge.h"

using gauge::Gauge;
using gauge::percentFromMv;

static const uint32_t kHour = 3600000UL;

void setUp() {}
void tearDown() {}

static void test_percent_curve() {
  TEST_ASSERT_EQUAL_INT(100, percentFromMv(4200));
  TEST_ASSERT_EQUAL_INT(100, percentFromMv(4180));
  TEST_ASSERT_EQUAL_INT(61, percentFromMv(3907));
  TEST_ASSERT_EQUAL_INT(0, percentFromMv(3300));
  TEST_ASSERT_EQUAL_INT(0, percentFromMv(2600));
  // Between points, and never going up as the voltage falls.
  int last = 101;
  for (int mv = 4250; mv >= 3200; mv -= 5) {
    int p = percentFromMv(mv);
    TEST_ASSERT_TRUE(p <= last);
    last = p;
  }
  // Knee warning voltage is a few percent.
  TEST_ASSERT_INT_WITHIN(1, 4, percentFromMv(3450));
}

// Feeds a straight-line run: percent falls 'perHour' each hour from 'mv0'.
static uint16_t mvForPercent(int pct) {
  for (int mv = 4200; mv >= 3300; mv--)
    if (percentFromMv(mv) <= pct) return mv;
  return 3300;
}

static void test_learning_then_estimate() {
  Gauge g;
  g.begin(gauge::Stored());
  g.onBattery(mvForPercent(90), 0);
  TEST_ASSERT_FALSE(g.estimate().known);
  TEST_ASSERT_EQUAL_INT(90, g.estimate().percent);
  // 3 % an hour: rough after half an hour and 2 %, sure after 2 h and 5 %.
  g.onBattery(mvForPercent(87), kHour);
  gauge::Estimate e = g.estimate();
  TEST_ASSERT_TRUE(e.known);
  TEST_ASSERT_TRUE(e.rough);
  TEST_ASSERT_FLOAT_WITHIN(1.5f, 29.0f, e.hoursLeft);
  g.onBattery(mvForPercent(81), 3 * kHour);
  e = g.estimate();
  TEST_ASSERT_FALSE(e.rough);
  TEST_ASSERT_FLOAT_WITHIN(1.0f, 27.0f, e.hoursLeft);
  TEST_ASSERT_FLOAT_WITHIN(0.01f, 3.0f, e.learnedHours);
}

static void test_switch_off_keeps_learning_but_not_off_time() {
  Gauge g;
  g.begin(gauge::Stored());
  g.onBattery(mvForPercent(80), 0);
  g.onBattery(mvForPercent(74), 2 * kHour);
  gauge::Stored kept = g.snapshot();
  TEST_ASSERT_FLOAT_WITHIN(0.01f, 2.0f, kept.hours);

  // Off overnight with the GPS draining: back on 4 % lower, millis from zero.
  Gauge g2;
  g2.begin(kept);
  g2.onBattery(mvForPercent(70), 0);
  g2.onBattery(mvForPercent(67), kHour);
  gauge::Estimate e = g2.estimate();
  // 6 % in 2 h plus 3 % in 1 h: 3 % an hour; the 4 % lost while off isn't counted.
  TEST_ASSERT_FLOAT_WITHIN(0.01f, 3.0f, e.learnedHours);
  TEST_ASSERT_FLOAT_WITHIN(1.0f, 67.0f / 3.0f, e.hoursLeft);
}

static void test_new_pack_starts_again() {
  Gauge g;
  g.begin(gauge::Stored());
  g.onBattery(mvForPercent(40), 0);
  g.onBattery(mvForPercent(30), 3 * kHour);
  g.offBattery();  // on USB to charge
  g.onBattery(mvForPercent(100), 4 * kHour);
  gauge::Estimate e = g.estimate();
  TEST_ASSERT_FALSE(e.known);
  TEST_ASSERT_FLOAT_WITHIN(0.01f, 0.0f, e.learnedHours);

  // A small rise (the cell recovering while off) is the same pack.
  Gauge h;
  gauge::Stored s;
  s.hours = 5;
  s.dropPct = 15;
  s.lastPct = 50;
  h.begin(s);
  h.onBattery(mvForPercent(53), 0);
  TEST_ASSERT_FLOAT_WITHIN(0.01f, 5.0f, h.estimate().learnedHours);
}

int main() {
  UNITY_BEGIN();
  RUN_TEST(test_percent_curve);
  RUN_TEST(test_learning_then_estimate);
  RUN_TEST(test_switch_off_keeps_learning_but_not_off_time);
  RUN_TEST(test_new_pack_starts_again);
  return UNITY_END();
}
