// The base finder (base_spot.h): where the logger spent the night.
#include <stdlib.h>
#include <unity.h>

#include "base_spot.h"

void setUp() { setenv("TZ", "AEST-10AEDT,M10.1.0,M4.1.0/3", 1); tzset(); }
void tearDown() {}

// About 1 m of latitude.
static const double kM = 1.0 / 111320.0;
static const double kLat = -37.75, kLon = 148.80;  // Sydenham Inlet
static const int64_t kT0 = 1765098000;            // 2025-12-07 20:00 AEDT

static void test_stays_put_and_is_adopted() {
  base::Finder f;
  f.arm();
  for (int s = 0; s < 300; s += 10) TEST_ASSERT_FALSE(f.add(kT0 + s, kLat + (s % 20) * kM, kLon, 1.0));
  TEST_ASSERT_TRUE(f.add(kT0 + 300, kLat, kLon, 1.0));
  TEST_ASSERT_DOUBLE_WITHIN(1e-9, kLat, f.lat());
  TEST_ASSERT_FALSE(f.armed());
  TEST_ASSERT_FALSE(f.add(kT0 + 400, kLat, kLon, 1.0));  // once a night: disarmed now
}

static void test_moving_never_adopts() {
  base::Finder f;
  f.arm();
  // Out on the water at 2 m/s: always more than 50 m from where it was 5 min ago.
  for (int s = 0; s <= 1800; s += 10) TEST_ASSERT_FALSE(f.add(kT0 + s, kLat + 2 * s * kM, kLon, 1.0));
  // Then it stops (at the last fix, 1800 s in): adopted 5 min later, there.
  double stop = kLat + 3600 * kM;
  for (int s = 1810; s < 2100; s += 10) TEST_ASSERT_FALSE(f.add(kT0 + s, stop, kLon, 1.0));
  TEST_ASSERT_TRUE(f.add(kT0 + 2100, stop, kLon, 1.0));
  TEST_ASSERT_DOUBLE_WITHIN(1e-9, stop, f.lat());
}

static void test_bad_fixes_and_unarmed_are_ignored() {
  base::Finder f;
  TEST_ASSERT_FALSE(f.add(kT0, kLat, kLon, 1.0));  // not armed
  f.arm();
  for (int s = 0; s <= 600; s += 10) TEST_ASSERT_FALSE(f.add(kT0 + s, kLat, kLon, 9.9));  // HDOP too high
  TEST_ASSERT_TRUE(f.armed());
}

static void test_nights_turn_at_4am() {
  // 2025-12-08 03:59 AEDT is still the night of the 7th; 04:00 is the 8th's.
  time_t t359 = 1765126740, t400 = 1765126800;
  TEST_ASSERT_EQUAL_UINT32(20251207, base::night(t359));
  TEST_ASSERT_EQUAL_UINT32(20251208, base::night(t400));
}

int main() {
  UNITY_BEGIN();
  RUN_TEST(test_stays_put_and_is_adopted);
  RUN_TEST(test_moving_never_adopts);
  RUN_TEST(test_bad_fixes_and_unarmed_are_ignored);
  RUN_TEST(test_nights_turn_at_4am);
  return UNITY_END();
}
