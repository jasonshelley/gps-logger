// Native unit tests for the data stream helpers (src/rowcheck.cpp, docs/data-format.md).
//   pio test -e native

#include <string.h>
#include <unity.h>

#include "rowcheck.h"

void setUp() {}
void tearDown() {}

static void test_crc16_check_value() {
  // The standard check value for CRC-16/CCITT-FALSE.
  TEST_ASSERT_EQUAL_HEX16(0x29B1, rowcheck::crc16("123456789", 9));
  TEST_ASSERT_EQUAL_HEX16(0xFFFF, rowcheck::crc16("", 0));
}

static void test_seal_then_verify() {
  char buf[64] = "2026-11-30T01:02:03Z,-33.850000,151.200000";
  size_t len = rowcheck::seal(buf, strlen(buf), sizeof(buf));
  TEST_ASSERT_EQUAL(strlen(buf), len);
  TEST_ASSERT_EQUAL_CHAR('\n', buf[len - 1]);
  TEST_ASSERT_EQUAL_CHAR(',', buf[len - 6]);
  TEST_ASSERT_TRUE(rowcheck::verify(buf, len - 1));
}

static void test_verify_allows_cr() {
  char buf[64] = "a,b,c";
  size_t len = rowcheck::seal(buf, 5, sizeof(buf));
  buf[len - 1] = '\r';  // a CRLF line with the LF already stripped
  TEST_ASSERT_TRUE(rowcheck::verify(buf, len));
}

static void test_verify_rejects_damage() {
  char buf[64] = "2026-11-30T01:02:03Z,catch,1";
  size_t len = rowcheck::seal(buf, strlen(buf), sizeof(buf));
  // A half-written row (power cut mid-write) fails.
  TEST_ASSERT_FALSE(rowcheck::verify(buf, 12));
  // One changed character fails.
  buf[3] = '7';
  TEST_ASSERT_FALSE(rowcheck::verify(buf, len - 1));
  TEST_ASSERT_FALSE(rowcheck::verify("", 0));
  TEST_ASSERT_FALSE(rowcheck::verify("time_utc,lat,lon,check", 22));  // the header
}

static void test_seal_needs_room() {
  char buf[10] = "abcd";
  TEST_ASSERT_EQUAL(0, rowcheck::seal(buf, 4, 10));  // needs 4 + 7 = 11
  TEST_ASSERT_EQUAL_STRING("abcd", buf);
  char ok[11] = "abcd";
  TEST_ASSERT_EQUAL(10, rowcheck::seal(ok, 4, 11));
}

static void test_paths() {
  char p[48];
  // 2026-11-29T23:59:59Z: still the 29th in UTC (the 30th in Sydney).
  TEST_ASSERT_TRUE(rowcheck::streamPath("track", 1795996799, p, sizeof(p)));
  TEST_ASSERT_EQUAL_STRING("/data/track/2026/20261129.csv", p);
  TEST_ASSERT_TRUE(rowcheck::streamPath("track", 1795996800, p, sizeof(p)));
  TEST_ASSERT_EQUAL_STRING("/data/track/2026/20261130.csv", p);
  TEST_ASSERT_TRUE(rowcheck::streamPath("events", 0, p, sizeof(p)));
  TEST_ASSERT_EQUAL_STRING("/data/events/undated.csv", p);
  TEST_ASSERT_TRUE(rowcheck::streamDir("power", 1798761600, p, sizeof(p)));  // 2027-01-01T00:00:00Z
  TEST_ASSERT_EQUAL_STRING("/data/power/2027", p);
  TEST_ASSERT_TRUE(rowcheck::streamPath("power", 1709164800, p, sizeof(p)));  // 2024-02-29T00:00:00Z
  TEST_ASSERT_EQUAL_STRING("/data/power/2024/20240229.csv", p);
  TEST_ASSERT_FALSE(rowcheck::streamPath("track", 1795996800, p, 10));
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_crc16_check_value);
  RUN_TEST(test_seal_then_verify);
  RUN_TEST(test_verify_allows_cr);
  RUN_TEST(test_verify_rejects_damage);
  RUN_TEST(test_seal_needs_room);
  RUN_TEST(test_paths);
  return UNITY_END();
}
