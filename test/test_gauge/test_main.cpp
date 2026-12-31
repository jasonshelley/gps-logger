// Native unit tests for the battery gauge (src/battery_gauge.cpp).
//   pio test -e native -f test_gauge

#include <unity.h>

#include "battery_gauge.h"

using gauge::Gauge;
using gauge::percentFromMv;

static const uint32_t kMin = 60000UL;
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

// The voltage for a percentage (to the millivolt).
static uint16_t mvForPercent(float pct) {
  for (int mv = 4200; mv >= 3300; mv--)
    if (gauge::percentExact(mv) <= pct) return mv;
  return 3300;
}

// Steady readings every 10 s from t0 to t1, the percentage falling in a straight
// line from p0 to p1.
static void run(Gauge& g, uint32_t t0, uint32_t t1, float p0, float p1) {
  for (uint32_t t = t0; t <= t1; t += 10000) {
    float p = p0 + (p1 - p0) * (float)(t - t0) / (float)(t1 - t0);
    g.onBattery(mvForPercent(p), t, true);
  }
}

static void test_learning_then_estimate() {
  Gauge g;
  g.begin(gauge::Stored());
  run(g, 0, 2 * kMin, 90, 90);
  TEST_ASSERT_FALSE(g.estimate().known);
  TEST_ASSERT_EQUAL_INT(90, g.estimate().percent);
  // 3 % an hour: rough after half an hour and 2 %, sure after 2 h and 5 %.
  run(g, 2 * kMin, kHour, 90, 87.1f);
  gauge::Estimate e = g.estimate();
  TEST_ASSERT_TRUE(e.known);
  TEST_ASSERT_TRUE(e.rough);
  TEST_ASSERT_FLOAT_WITHIN(3.0f, 29.0f, e.hoursLeft);
  run(g, kHour, 3 * kHour, 87.1f, 81);
  e = g.estimate();
  TEST_ASSERT_FALSE(e.rough);
  TEST_ASSERT_FLOAT_WITHIN(1.5f, 27.0f, e.hoursLeft);
  TEST_ASSERT_FLOAT_WITHIN(0.05f, 3.0f, e.learnedHours);
}

// The reported problem: the screen bright for 30 s every few minutes pulls the
// voltage down (here by 5 %), and it recovers when the screen dims. Neither the
// percentage nor the time left may go up when it recovers.
static void test_bright_screen_dips_dont_count() {
  Gauge g;
  g.begin(gauge::Stored());
  const float perHour = 3.0f;
  float lastPct = 101, lastLeft = 1e9f;
  bool bright = false;
  uint32_t since = 0;
  for (uint32_t t = 0; t <= 6 * kHour; t += 1000) {
    float truePct = 80.0f - perHour * (float)t / kHour;
    // Woken for 30 s every 4 min; steady once dim for 30 s.
    uint32_t inCycle = t % (4 * kMin);
    bool nowBright = inCycle < 30000;
    if (nowBright != bright) {
      bright = nowBright;
      since = t;
    }
    bool steady = !bright && t - since >= 30000;
    float seen = bright ? truePct - 5 : truePct;
    g.onBattery(mvForPercent(seen), t, steady);
    gauge::Estimate e = g.estimate();
    // (Before its first steady minute, a new pack shows its reading as is.)
    if (t >= 2 * kMin) TEST_ASSERT_TRUE(e.percent <= lastPct);
    lastPct = e.percent;
    if (e.known && !e.rough) {
      // A whole-percent step in the reading can nudge it, but never an hour.
      TEST_ASSERT_TRUE(e.hoursLeft <= lastLeft + 1.0f);
      lastLeft = e.hoursLeft;
    }
  }
  gauge::Estimate e = g.estimate();
  TEST_ASSERT_INT_WITHIN(1, 62, e.percent);
  TEST_ASSERT_FLOAT_WITHIN(2.0f, 62.0f / perHour, e.hoursLeft);
}

static void test_dips_within_a_minute_ignored() {
  Gauge g;
  g.begin(gauge::Stored());
  run(g, 0, 2 * kMin, 70, 70);
  // An SD write or a GPS burst pulls one reading down: the minute's highest is used.
  for (uint32_t t = 2 * kMin; t <= 4 * kMin; t += 10000)
    g.onBattery(mvForPercent(t == 3 * kMin ? 64 : 70), t, true);
  TEST_ASSERT_EQUAL_INT(70, g.estimate().percent);
}

static void test_switch_off_keeps_learning_but_not_off_time() {
  Gauge g;
  g.begin(gauge::Stored());
  run(g, 0, 2 * kHour, 80, 74);
  gauge::Stored kept = g.snapshot();
  TEST_ASSERT_FLOAT_WITHIN(0.05f, 2.0f, kept.hours);

  // Off overnight with the GPS draining: back on 4 % lower, millis from zero.
  Gauge g2;
  g2.begin(kept);
  // Until a steady reading, it shows what it last saw.
  g2.onBattery(mvForPercent(68), 0, false);
  TEST_ASSERT_EQUAL_INT(74, g2.estimate().percent);
  run(g2, 30000, kHour + 30000, 70, 67);
  gauge::Estimate e = g2.estimate();
  // 6 % in 2 h plus 3 % in 1 h: 3 % an hour; the 4 % lost while off isn't counted.
  TEST_ASSERT_FLOAT_WITHIN(0.1f, 3.0f, e.learnedHours);
  TEST_ASSERT_FLOAT_WITHIN(1.5f, 67.0f / 3.0f, e.hoursLeft);
}

// After a rest the cell reads higher: the same pack, and the percentage stays put.
static void test_rest_recovery_is_the_same_pack() {
  gauge::Stored s;
  s.hours = 5;
  s.dropPct = 15;
  s.lastPct = 50;
  Gauge g;
  g.begin(s);
  g.onBattery(mvForPercent(62), 0, false);
  TEST_ASSERT_EQUAL_INT(50, g.estimate().percent);
  TEST_ASSERT_TRUE(g.estimate().known);
  float left = g.estimate().hoursLeft;
  run(g, 30000, 10 * kMin, 62, 61);
  gauge::Estimate e = g.estimate();
  TEST_ASSERT_EQUAL_INT(50, e.percent);
  TEST_ASSERT_TRUE(e.hoursLeft <= left + 1.0f);
  TEST_ASSERT_FLOAT_WITHIN(0.2f, 5.15f, e.learnedHours);
}

static void test_new_pack_starts_again() {
  // Charged on USB: a rise of more than 5 % after the charger is a new pack.
  Gauge g;
  g.begin(gauge::Stored());
  run(g, 0, 3 * kHour, 40, 30);
  g.offBattery();
  g.onBattery(mvForPercent(38), 4 * kHour, false);
  TEST_ASSERT_EQUAL_INT(38, g.estimate().percent);
  TEST_ASSERT_FALSE(g.estimate().known);
  run(g, 4 * kHour, 4 * kHour + 2 * kMin, 38, 38);
  gauge::Estimate e = g.estimate();
  TEST_ASSERT_EQUAL_INT(38, e.percent);
  TEST_ASSERT_FALSE(e.known);
  TEST_ASSERT_FLOAT_WITHIN(0.05f, 0.03f, e.learnedHours);

  // Swapped while off: more than 20 % up.
  gauge::Stored s;
  s.hours = 5;
  s.dropPct = 15;
  s.lastPct = 50;
  Gauge h;
  h.begin(s);
  run(h, 0, 2 * kMin, 75, 75);
  TEST_ASSERT_EQUAL_INT(75, h.estimate().percent);
  TEST_ASSERT_FALSE(h.estimate().known);

  // Topped up while off: reads nearly full.
  s.lastPct = 88;
  Gauge k;
  k.begin(s);
  k.onBattery(mvForPercent(99), 0, false);
  TEST_ASSERT_EQUAL_INT(99, k.estimate().percent);
  run(k, 0, 2 * kMin, 99, 99);
  TEST_ASSERT_EQUAL_INT(99, k.estimate().percent);
  TEST_ASSERT_FALSE(k.estimate().known);
}

int main() {
  UNITY_BEGIN();
  RUN_TEST(test_percent_curve);
  RUN_TEST(test_learning_then_estimate);
  RUN_TEST(test_bright_screen_dips_dont_count);
  RUN_TEST(test_dips_within_a_minute_ignored);
  RUN_TEST(test_switch_off_keeps_learning_but_not_off_time);
  RUN_TEST(test_rest_recovery_is_the_same_pack);
  RUN_TEST(test_new_pack_starts_again);
  return UNITY_END();
}
