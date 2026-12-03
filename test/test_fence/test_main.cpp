// Native unit tests for the home geofence (src/geofence.cpp).
//   pio test -e native -f test_fence

#include <unity.h>

#include "geofence.h"

using fence::Change;
using fence::Fence;
using fence::Home;
using fence::State;

// About 1 m of latitude in degrees.
static const double kM = 1.0 / 111195.0;
static const double kHomeLat = -33.8, kHomeLon = 151.2;

static Fence make() {
  Home h;
  h.set = true;
  h.lat = kHomeLat;
  h.lon = kHomeLon;
  h.radiusM = 100;
  Fence f;
  f.begin(h, State());
  return f;
}

// A fix 'north' metres north of home at time t.
static Change at(Fence& f, int64_t t, double north, bool moved = false, double hdop = 1.0) {
  return f.add(t, kHomeLat + north * kM, kHomeLon, hdop, moved);
}

void setUp() {}
void tearDown() {}

static void test_leaving_needs_margin_time_and_a_move() {
  Fence f = make();
  // Just past the circle but inside the margin: never a trip.
  for (int t = 0; t < 600; t += 10) TEST_ASSERT_EQUAL(Change::None, at(f, t, 190, true));
  TEST_ASSERT_FALSE(f.away());
  // Past the margin with moves, but only for 110 s: not yet.
  for (int t = 1000; t <= 1110; t += 10) TEST_ASSERT_EQUAL(Change::None, at(f, t, 250, true));
  // At 120 s it's a trip, and it started at the first fix out there.
  TEST_ASSERT_EQUAL(Change::Left, at(f, 1120, 260, true));
  TEST_ASSERT_TRUE(f.away());
  TEST_ASSERT_EQUAL_INT64(1000, f.state().changedAt);
}

static void test_wander_through_a_window_is_not_a_trip() {
  Fence f = make();
  // Far out for ages, but the movement rule never counts a move (jitter).
  for (int t = 0; t < 3600; t += 10) TEST_ASSERT_EQUAL(Change::None, at(f, t, 300, false));
  TEST_ASSERT_FALSE(f.away());
}

static void test_poor_fixes_are_ignored() {
  Fence f = make();
  for (int t = 0; t < 600; t += 10) TEST_ASSERT_EQUAL(Change::None, at(f, t, 5000, true, 9.9));
  TEST_ASSERT_FALSE(f.away());
}

static void test_one_fix_back_inside_restarts_the_leave_timer() {
  Fence f = make();
  for (int t = 0; t <= 100; t += 10) at(f, t, 250, true);
  at(f, 110, 50);  // back near home
  for (int t = 120; t < 240; t += 10) TEST_ASSERT_EQUAL(Change::None, at(f, t, 250, true));
  TEST_ASSERT_EQUAL(Change::Left, at(f, 240, 250, true));
  TEST_ASSERT_EQUAL_INT64(120, f.state().changedAt);
}

static void test_returning_takes_15_minutes_inside() {
  Fence f = make();
  for (int t = 0; t <= 120; t += 10) at(f, t, 1000, true);
  TEST_ASSERT_TRUE(f.away());
  // Inside the margin but outside the circle: still away.
  for (int t = 2000; t < 4000; t += 10) TEST_ASSERT_EQUAL(Change::None, at(f, t, 150));
  // Inside the circle, with one stray fix out at 4500 s that restarts the wait.
  for (int t = 4000; t < 4500; t += 10) at(f, t, 20);
  at(f, 4500, 400);
  for (int t = 4510; t < 4510 + 900; t += 10) TEST_ASSERT_EQUAL(Change::None, at(f, t, 20));
  TEST_ASSERT_EQUAL(Change::Returned, at(f, 4510 + 900, 20));
  TEST_ASSERT_FALSE(f.away());
  TEST_ASSERT_EQUAL_INT64(4510, f.state().changedAt);
}

static void test_coming_home_survives_a_switch_off() {
  Fence f = make();
  for (int t = 0; t <= 120; t += 10) at(f, t, 1000, true);
  for (int t = 5000; t < 5300; t += 10) at(f, t, 10);
  // Switched off at home; the state is saved and loaded at the next switch-on.
  State saved = f.state();
  Fence g;
  g.begin(f.home(), saved);
  // The next morning's first fix at home ends yesterday's trip when it got back.
  TEST_ASSERT_EQUAL(Change::Returned, at(g, 90000, 10));
  TEST_ASSERT_EQUAL_INT64(5000, g.state().changedAt);
}

static void test_no_home_never_changes() {
  Fence f;
  f.begin(Home(), State());
  for (int t = 0; t < 600; t += 10) TEST_ASSERT_EQUAL(Change::None, f.add(t, 0, (double)t, 1.0, true));
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_leaving_needs_margin_time_and_a_move);
  RUN_TEST(test_wander_through_a_window_is_not_a_trip);
  RUN_TEST(test_poor_fixes_are_ignored);
  RUN_TEST(test_one_fix_back_inside_restarts_the_leave_timer);
  RUN_TEST(test_returning_takes_15_minutes_inside);
  RUN_TEST(test_coming_home_survives_a_switch_off);
  RUN_TEST(test_no_home_never_changes);
  return UNITY_END();
}
