// Which rows Start fresh leaves on the logger (src/log_split.h).
//   pio test -e native -f test_log_split

#include <unity.h>

#include <algorithm>

#include "log_split.h"

using namespace logsplit;

void setUp() {}
void tearDown() {}

struct In {
  std::string s;
  size_t at = 0;
  size_t step = 7;  // short reads, so rows straddle them
  int read(uint8_t* b, size_t n) {
    n = std::min({n, step, s.size() - at});
    memcpy(b, s.data() + at, n);
    at += n;
    return (int)n;
  }
};
struct Out {
  std::string s;
  bool full = false;
  size_t write(const uint8_t* b, size_t n) {
    if (full) return n - 1;
    s.append((const char*)b, n);
    return n;
  }
};
static void none(const std::string&) {}

static const char* kHead = "time_utc,boot,uptime_ms,type,detail,check\n";

static void test_from_a_moment() {
  std::string before = "2026-12-27T01:59:59Z,41,10,catch,,AAAA\n";
  std::string after = "2026-12-27T02:00:00Z,42,20,clock,,BBBB\nbroken by a power cut\n2026-12-27T03:00:00Z,42,30,catch,,CCCC\n";
  In in{kHead + before + after + "2026-12-27T04:0"};
  Out out;
  uint32_t kept;
  Boots boots;
  TEST_ASSERT_TRUE(copyRows(in, out, From("2026-12-27T02:00:00Z"), [&](const std::string& r) {
    unsigned long b;
    if (clockBoot(r, b)) boots.insert(b);
  }, kept));
  TEST_ASSERT_EQUAL_STRING((kHead + after + "2026-12-27T04:0").c_str(), out.s.c_str());
  TEST_ASSERT_EQUAL_UINT32(4, kept);
  TEST_ASSERT_EQUAL_INT(1, (int)boots.size());
  TEST_ASSERT_EQUAL_INT(1, (int)boots.count(42));
}

static void test_all_older() {
  In in{std::string(kHead) + "2026-12-27T01:00:00Z,1,2,catch,,AAAA\n"};
  Out out;
  uint32_t kept;
  TEST_ASSERT_TRUE(copyRows(in, out, From("2026-12-27T02:00:00Z"), none, kept));
  TEST_ASSERT_EQUAL_UINT32(0, kept);
}

static void test_undated_by_boot() {
  In in{std::string(kHead) + ",4,10,catch,,A\n,42,11,catch,,B\n,43,12,catch,,C\n"};
  Out out;
  uint32_t kept;
  Boots boots{42};
  TEST_ASSERT_TRUE(copyRows(in, out, FromBoots(boots), none, kept));
  TEST_ASSERT_EQUAL_STRING((std::string(kHead) + ",42,11,catch,,B\n").c_str(), out.s.c_str());
}

static void test_big_file_and_full_card() {
  std::string rows;
  for (int i = 0; i < 2000; i++) rows += "2026-12-27T05:00:00Z,-33.0,151.0,1.0,DDDD\n";
  In in{rows, 0, 5000};
  Out out;
  uint32_t kept;
  TEST_ASSERT_TRUE(copyRows(in, out, From("2026-12-27T02:00:00Z"), none, kept));
  TEST_ASSERT_TRUE(out.s == rows);
  In again{rows, 0, 5000};
  Out full;
  full.full = true;
  TEST_ASSERT_FALSE(copyRows(again, full, From("2026-12-27T02:00:00Z"), none, kept));
}

int main() {
  UNITY_BEGIN();
  RUN_TEST(test_from_a_moment);
  RUN_TEST(test_all_older);
  RUN_TEST(test_undated_by_boot);
  RUN_TEST(test_big_file_and_full_card);
  return UNITY_END();
}
