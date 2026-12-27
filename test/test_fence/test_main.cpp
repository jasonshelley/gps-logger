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
static Change at(Fence& f, int64_t t, double north, double hdop = 1.0) {
  return f.add(t, kHomeLat + north * kM, kHomeLon, hdop);
}

void setUp() {}
void tearDown() {}

// Fixes come about once a second.
static void test_leaving_takes_30_fixes_past_the_margin() {
  Fence f = make();
  // Just past the circle but inside the margin: never a trip.
  for (int t = 0; t < 600; t++) TEST_ASSERT_EQUAL(Change::None, at(f, t, 190));
  TEST_ASSERT_FALSE(f.away());
  // Past the margin: 29 fixes aren't enough ...
  for (int t = 1000; t < 1029; t++) TEST_ASSERT_EQUAL(Change::None, at(f, t, 250));
  // ... the 30th makes it a trip, which started at the first fix out there.
  TEST_ASSERT_EQUAL(Change::Left, at(f, 1029, 260));
  TEST_ASSERT_TRUE(f.away());
  TEST_ASSERT_EQUAL_INT64(1000, f.state().changedAt);
}

static void test_wander_through_a_window_is_not_a_trip() {
  Fence f = make();
  // Indoors the position wanders up to about 100 m, often for minutes on end:
  // it never gets past the margin.
  for (int t = 0; t < 3600; t++) TEST_ASSERT_EQUAL(Change::None, at(f, t, (t / 60) % 2 ? 110 : -110));
  TEST_ASSERT_FALSE(f.away());
}

static void test_poor_fixes_are_skipped() {
  Fence f = make();
  for (int t = 0; t < 600; t++) TEST_ASSERT_EQUAL(Change::None, at(f, t, 5000, 9.9));
  TEST_ASSERT_FALSE(f.away());
  // Poor fixes in the middle of a run neither count nor break it.
  for (int t = 1000; t < 1020; t++) at(f, t, 300);
  for (int t = 1020; t < 1100; t++) TEST_ASSERT_EQUAL(Change::None, at(f, t, 20, 9.9));
  for (int t = 1100; t < 1109; t++) TEST_ASSERT_EQUAL(Change::None, at(f, t, 300));
  TEST_ASSERT_EQUAL(Change::Left, at(f, 1109, 300));
  TEST_ASSERT_EQUAL_INT64(1000, f.state().changedAt);
}

static void test_one_fix_back_inside_restarts_the_count() {
  Fence f = make();
  for (int t = 0; t < 25; t++) at(f, t, 250);
  at(f, 25, 150);  // a stray fix within the margin
  for (int t = 26; t < 55; t++) TEST_ASSERT_EQUAL(Change::None, at(f, t, 250));
  TEST_ASSERT_EQUAL(Change::Left, at(f, 55, 250));
  TEST_ASSERT_EQUAL_INT64(26, f.state().changedAt);
}

static void test_returning_takes_30_fixes_inside() {
  Fence f = make();
  for (int t = 0; t < 30; t++) at(f, t, 1000);
  TEST_ASSERT_TRUE(f.away());
  // Inside the margin but outside the circle: still away.
  for (int t = 2000; t < 4000; t++) TEST_ASSERT_EQUAL(Change::None, at(f, t, 150));
  // Inside the circle, with one stray fix out at 4020 s that starts the count again.
  for (int t = 4000; t < 4020; t++) TEST_ASSERT_EQUAL(Change::None, at(f, t, 20));
  at(f, 4020, 400);
  for (int t = 4021; t < 4050; t++) TEST_ASSERT_EQUAL(Change::None, at(f, t, 20));
  TEST_ASSERT_EQUAL(Change::Returned, at(f, 4050, 20));
  TEST_ASSERT_FALSE(f.away());
  TEST_ASSERT_EQUAL_INT64(4021, f.state().changedAt);
}

static void test_coming_home_survives_a_switch_off() {
  Fence f = make();
  for (int t = 0; t < 30; t++) at(f, t, 1000);
  for (int t = 5000; t < 5010; t++) at(f, t, 10);
  // Switched off 10 fixes after getting home; the state is saved and loaded at
  // the next switch-on.
  State saved = f.state();
  Fence g;
  g.begin(f.home(), saved);
  // The next morning's fixes at home finish the count and end yesterday's trip
  // when it got back.
  for (int t = 90000; t < 90019; t++) TEST_ASSERT_EQUAL(Change::None, at(g, t, 10));
  TEST_ASSERT_EQUAL(Change::Returned, at(g, 90019, 10));
  TEST_ASSERT_EQUAL_INT64(5000, g.state().changedAt);
}

static void test_state_saved_by_older_firmware_keeps_its_time() {
  // Older firmware saved inSince but no count: the count starts from there.
  Fence f = make();
  State s;
  s.away = true;
  s.changedAt = 100;
  s.inSince = 5000;
  f.begin(f.home(), s);
  for (int t = 90000; t < 90029; t++) TEST_ASSERT_EQUAL(Change::None, at(f, t, 10));
  TEST_ASSERT_EQUAL(Change::Returned, at(f, 90029, 10));
  TEST_ASSERT_EQUAL_INT64(5000, f.state().changedAt);
}

static void test_no_home_never_changes() {
  Fence f;
  f.begin(Home(), State());
  for (int t = 0; t < 600; t += 10) TEST_ASSERT_EQUAL(Change::None, f.add(t, 0, (double)t, 1.0));
}

static void test_zone_shows_the_edge_of_home() {
  Fence f = make();
  int64_t t = 0;
  auto run = [&](int n, double north, double hdop = 1.0) { for (int i = 0; i < n; i++) at(f, t++, north, hdop); };
  run(10, 50);
  TEST_ASSERT_TRUE(f.zone() == fence::Zone::Home);
  run(FENCE_EDGE_FIXES - 1, 150);  // past the circle, inside the margin
  TEST_ASSERT_TRUE(f.zone() == fence::Zone::Home);
  run(3, 150, 9.0);  // rough fixes don't count
  TEST_ASSERT_TRUE(f.zone() == fence::Zone::Home);
  run(1, 150);
  TEST_ASSERT_TRUE(f.zone() == fence::Zone::Edge);
  run(1, 50);  // back in
  TEST_ASSERT_TRUE(f.zone() == fence::Zone::Home);
  run(FENCE_LEAVE_FIXES - 1, 300);
  TEST_ASSERT_TRUE(f.zone() == fence::Zone::Edge);
  run(1, 300);
  TEST_ASSERT_TRUE(f.zone() == fence::Zone::Away);
  run(FENCE_EDGE_FIXES, 50);  // coming home
  TEST_ASSERT_TRUE(f.zone() == fence::Zone::Edge);
  TEST_ASSERT_TRUE(f.away());
  run(FENCE_RETURN_FIXES - FENCE_EDGE_FIXES, 50);
  TEST_ASSERT_TRUE(f.zone() == fence::Zone::Home);
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_leaving_takes_30_fixes_past_the_margin);
  RUN_TEST(test_wander_through_a_window_is_not_a_trip);
  RUN_TEST(test_poor_fixes_are_skipped);
  RUN_TEST(test_one_fix_back_inside_restarts_the_count);
  RUN_TEST(test_returning_takes_30_fixes_inside);
  RUN_TEST(test_coming_home_survives_a_switch_off);
  RUN_TEST(test_state_saved_by_older_firmware_keeps_its_time);
  RUN_TEST(test_no_home_never_changes);
  RUN_TEST(test_zone_shows_the_edge_of_home);
  return UNITY_END();
}
