// Native unit tests for the fishing game's achievements (src/game_rules.cpp).
// The cases are in test-data/game_cases.txt, shared with the app's tests.
//   pio test -e native -f test_game

#include <unity.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <string>
#include <vector>

#include "game_rules.h"

void setUp() {}
void tearDown() {}

static const char* const kIds[game::kKindCount] = {
    "FirstBlood", "EarlyBird", "GoldenHour", "NightOwl",     "HotStreak",      "OnFire",     "HatTrick", "DroughtBreaker",
    "DoubleHookup", "Equaliser", "LeadChange", "EveryoneScores", "TripWinner", "LastCast", "Comeback"};

static FILE* openCases() {
  const char* dirs[] = {"test-data/", "../test-data/", "../../test-data/", "../../../test-data/"};
  for (const char* d : dirs) {
    std::string p = std::string(d) + "game_cases.txt";
    if (FILE* f = fopen(p.c_str(), "r")) return f;
  }
  return nullptr;
}

static std::string describe(const game::Award* a, int n) {
  std::string s;
  for (int i = 0; i < n; i++) {
    char buf[64];
    if (a[i].catchIndex == game::kNoCatch) snprintf(buf, sizeof(buf), "%s:%d@end", kIds[a[i].kind], a[i].angler);
    else snprintf(buf, sizeof(buf), "%s:%d@%d", kIds[a[i].kind], a[i].angler, a[i].catchIndex);
    if (!s.empty()) s += " ";
    s += buf;
  }
  return n ? s : "none";
}

static void test_shared_cases() {
  FILE* f = openCases();
  TEST_ASSERT_NOT_NULL_MESSAGE(f, "test-data/game_cases.txt not found; run from the project folder");
  char line[256];
  std::string name, expect;
  std::vector<game::Catch> catches;
  game::Trip trip;
  long long base = 0;
  int cases = 0;
  while (fgets(line, sizeof(line), f)) {
    line[strcspn(line, "\r\n")] = 0;
    if (!strncmp(line, "case ", 5)) {
      name = line + 5;
      catches.clear();
      trip = game::Trip();
      expect.clear();
    } else if (!strncmp(line, "trip ", 5)) {
      char start[16];
      int anglers, home, over;
      TEST_ASSERT_EQUAL(5, sscanf(line, "trip anglers=%d base=%lld start=%15s home=%d over=%d", &anglers, &base, start,
                                  &home, &over));
      trip.anglers = anglers;
      trip.startUtc = strcmp(start, "-") ? base + atoll(start) * 60 : 0;
      trip.fromHome = home;
      trip.over = over;
    } else if (!strncmp(line, "c ", 2)) {
      game::Catch c;
      char mins[16];
      int angler, used = 0;
      TEST_ASSERT_EQUAL(2, sscanf(line, "c %15s %d%n", mins, &angler, &used));
      c.utc = strcmp(mins, "-") ? base + atoll(mins) * 60 : 0;
      c.angler = angler;
      const char* rest = line + used;
      c.undone = strstr(rest, " u") == rest;
      if (const char* fx = strstr(rest, "fix ")) {
        c.hasFix = sscanf(fx, "fix %f %f", &c.lat, &c.lon) == 2;
      }
      catches.push_back(c);
    } else if (!strncmp(line, "expect ", 7)) {
      expect = line + 7;
    } else if (!strcmp(line, "end")) {
      trip.catches = catches.data();
      trip.count = (int)catches.size();
      game::Award awards[64];
      int n = game::score(trip, awards, 64);
      std::string got = describe(awards, n);
      std::string msg = name + ": got " + got;
      TEST_ASSERT_EQUAL_STRING_MESSAGE(expect.c_str(), got.c_str(), msg.c_str());
      cases++;
    }
  }
  fclose(f);
  TEST_ASSERT_GREATER_THAN(5, cases);
}

static void test_totals_and_names() {
  game::Award a[] = {{game::FirstBlood, 0, 0}, {game::DoubleHookup, 1, 1}, {game::DoubleHookup, 0, 1}};
  int t[game::kMaxAnglers];
  game::totals(a, 3, t);
  TEST_ASSERT_EQUAL(45, t[0]);
  TEST_ASSERT_EQUAL(20, t[1]);
  TEST_ASSERT_EQUAL(0, t[2]);
  TEST_ASSERT_EQUAL_STRING("FIRST BLOOD", game::name(game::FirstBlood));
  TEST_ASSERT_TRUE(game::atTripEnd(game::TripWinner));
  TEST_ASSERT_FALSE(game::atTripEnd(game::HatTrick));
}

static void test_more_awards_than_room() {
  game::Catch c[3];
  for (int i = 0; i < 3; i++) c[i].angler = 0;
  game::Trip t;
  t.catches = c;
  t.count = 3;
  game::Award a[1];
  TEST_ASSERT_EQUAL(2, game::score(t, a, 1));  // First Blood and Hat Trick; only the first written
  TEST_ASSERT_EQUAL(game::FirstBlood, a[0].kind);
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_shared_cases);
  RUN_TEST(test_totals_and_names);
  RUN_TEST(test_more_awards_than_room);
  return UNITY_END();
}
