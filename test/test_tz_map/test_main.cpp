// The time zone at a position (tz_map.h), and its clock.
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unity.h>

#include <initializer_list>

#include "tz_map.h"

void setUp() {}
void tearDown() {}

static void is(const char* zone, double lat, double lon) {
  TEST_ASSERT_EQUAL_STRING(zone, tzmap::name(tzmap::zoneAt(lat, lon)));
}

static void test_australia() {
  is("Australia/Sydney", -33.87, 151.21);
  is("Australia/Sydney", -37.75, 148.80);    // Bemm River: Melbourne keeps Sydney's time
  is("Australia/Sydney", -28.194, 153.547);  // Tweed Heads
  is("Australia/Brisbane", -28.10, 153.44);  // Currumbin, 10 km away in Queensland
  is("Australia/Adelaide", -34.93, 138.60);
  is("Australia/Darwin", -12.46, 130.84);
  is("Australia/Perth", -31.95, 115.86);
  is("Australia/Hobart", -42.88, 147.33);
  is("Australia/Lord_Howe", -31.55, 159.08);
}

static void test_at_sea_is_the_time_ashore() {
  is("Australia/Sydney", -34.2, 152.4);    // 100 km off Sydney
  is("Australia/Brisbane", -26.5, 154.3);  // off Noosa
  is("Australia/Sydney", -38.4, 148.9);    // off Bemm River
}

static void test_the_rest_of_the_world() {
  is("Pacific/Auckland", -36.85, 174.76);
  is("Europe/London", 51.5, -0.12);
  is("America/New_York", 40.7, -74.0);
  // The corners of the map, and off it.
  for (double lat : {-90.0, 90.0, 500.0})
    for (double lon : {-180.0, 180.0, 500.0}) TEST_ASSERT_NOT_NULL(tzmap::name(tzmap::zoneAt(lat, lon)));
  TEST_ASSERT_NULL(tzmap::rule(-1));
  TEST_ASSERT_NULL(tzmap::rule(255));
}

static void clockIs(const char* want, double lat, double lon, time_t utc) {
  setenv("TZ", tzmap::rule(tzmap::zoneAt(lat, lon)), 1);
  tzset();
  struct tm tm;
  localtime_r(&utc, &tm);
  char buf[32];
  strftime(buf, sizeof(buf), "%Y-%m-%d %H:%M %Z", &tm);
  TEST_ASSERT_EQUAL_STRING(want, buf);
}

static void test_daylight_saving() {
  // Sunday 4 October 2026: Sydney's clocks go from 2 am to 3 am at 16:00 UTC on the 3rd.
  clockIs("2026-10-04 01:59 AEST", -33.87, 151.21, 1791043140);
  clockIs("2026-10-04 03:00 AEDT", -33.87, 151.21, 1791043200);
  clockIs("2026-10-04 02:00 AEST", -28.10, 153.44, 1791043200);  // Queensland has none
  // Sunday 4 April 2027: back from 3 am to 2 am.
  clockIs("2027-04-04 02:59 AEDT", -33.87, 151.21, 1806767940);
  clockIs("2027-04-04 02:00 AEST", -33.87, 151.21, 1806768000);
}

static void test_a_border_does_not_flick_the_clock() {
  tzmap::Chooser c;
  TEST_ASSERT_TRUE(c.add(-28.25, 153.55));  // NSW, settled at once
  int nsw = c.zone();
  for (int i = 0; i < 500; i++) TEST_ASSERT_FALSE(c.add(i % 50 ? -28.05 : -28.25, 153.44));
  TEST_ASSERT_EQUAL(nsw, c.zone());
  c.add(-28.25, 153.55);
  for (int i = 1; i < tzmap::Chooser::kSwitchFixes; i++) TEST_ASSERT_FALSE(c.add(-28.05, 153.44));
  TEST_ASSERT_TRUE(c.add(-28.05, 153.44));
  TEST_ASSERT_EQUAL_STRING("Australia/Brisbane", tzmap::name(c.zone()));
}

int main() {
  UNITY_BEGIN();
  RUN_TEST(test_australia);
  RUN_TEST(test_at_sea_is_the_time_ashore);
  RUN_TEST(test_the_rest_of_the_world);
  RUN_TEST(test_daylight_saving);
  RUN_TEST(test_a_border_does_not_flick_the_clock);
  return UNITY_END();
}
