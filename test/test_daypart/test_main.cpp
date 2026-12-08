// Native unit tests for the part of the day (src/daypart.cpp), which picks the
// catch page's background.
//   pio test -e native -f test_daypart

#include <unity.h>

#include "daypart.h"

using daypart::Part;

static const double kSydLat = -33.87, kSydLon = 151.21;
static const time_t kDec7 = 1765065600;  // 2025-12-07 00:00 UTC (11:00 AEDT)
static const long kAedt = 11 * 3600;

// Seconds after local midnight (AEDT) on 7 Dec 2025.
static time_t aedt(int h, int m) { return kDec7 - kAedt + h * 3600 + m * 60; }

void setUp() {}
void tearDown() {}

// Sydney, 7 Dec: sunrise 05:39 and sunset 19:59 AEDT by the almanac; allow 5 minutes.
static void test_sydney_sun_times() {
  time_t rise, set;
  bool up;
  TEST_ASSERT_TRUE(daypart::sunTimes(aedt(12, 0), kSydLat, kSydLon, rise, set, up));
  TEST_ASSERT_INT_WITHIN(5 * 60, aedt(5, 39), rise);
  TEST_ASSERT_INT_WITHIN(5 * 60, aedt(19, 59), set);
}

// London, 20 Jun 2026: sunrise 03:43 and sunset 20:21 UTC.
static void test_london_midsummer() {
  const time_t jun20 = 1781913600;  // 2026-06-20 00:00 UTC
  time_t rise, set;
  bool up;
  TEST_ASSERT_TRUE(daypart::sunTimes(jun20 + 12 * 3600, 51.5, -0.13, rise, set, up));
  TEST_ASSERT_INT_WITHIN(5 * 60, jun20 + 3 * 3600 + 43 * 60, rise);
  TEST_ASSERT_INT_WITHIN(5 * 60, jun20 + 20 * 3600 + 21 * 60, set);
}

static void test_parts_through_a_sydney_day() {
  TEST_ASSERT_EQUAL(Part::Night, daypart::at(aedt(2, 0), kSydLat, kSydLon));
  TEST_ASSERT_EQUAL(Part::Night, daypart::at(aedt(4, 40), kSydLat, kSydLon));    // > 45 min before sunrise
  TEST_ASSERT_EQUAL(Part::Morning, daypart::at(aedt(5, 0), kSydLat, kSydLon));
  TEST_ASSERT_EQUAL(Part::Morning, daypart::at(aedt(7, 30), kSydLat, kSydLon));  // < 2 h after
  TEST_ASSERT_EQUAL(Part::Daytime, daypart::at(aedt(7, 45), kSydLat, kSydLon));
  TEST_ASSERT_EQUAL(Part::Daytime, daypart::at(aedt(18, 30), kSydLat, kSydLon));
  TEST_ASSERT_EQUAL(Part::Evening, daypart::at(aedt(19, 0), kSydLat, kSydLon));  // within 75 min of sunset
  TEST_ASSERT_EQUAL(Part::Evening, daypart::at(aedt(20, 30), kSydLat, kSydLon));
  TEST_ASSERT_EQUAL(Part::Night, daypart::at(aedt(21, 0), kSydLat, kSydLon));
}

// Far north in midwinter the sun never rises; in midsummer it never sets.
static void test_polar() {
  const time_t dec21 = 1766275200;  // 2025-12-21 00:00 UTC
  TEST_ASSERT_EQUAL(Part::Night, daypart::at(dec21 + 12 * 3600, 78.2, 15.6));
  const time_t jun21 = 1782000000;
  TEST_ASSERT_EQUAL(Part::Daytime, daypart::at(jun21, 78.2, 15.6));
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_sydney_sun_times);
  RUN_TEST(test_london_midsummer);
  RUN_TEST(test_parts_through_a_sydney_day);
  RUN_TEST(test_polar);
  return UNITY_END();
}
