// Native unit tests for the fishing game's awards (src/game_rules.cpp).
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

static const char* const kIds[game::kKindCount] = {"Explorer", "HotSpot", "SessionWinner"};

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
  game::Session session;
  int cases = 0;
  while (fgets(line, sizeof(line), f)) {
    line[strcspn(line, "\r\n")] = 0;
    if (!strncmp(line, "case ", 5)) {
      name = line + 5;
      catches.clear();
      session = game::Session();
      expect.clear();
    } else if (!strncmp(line, "session ", 8)) {
      int anglers, over;
      TEST_ASSERT_EQUAL(2, sscanf(line, "session anglers=%d over=%d", &anglers, &over));
      session.anglers = anglers;
      session.over = over;
    } else if (!strncmp(line, "c ", 2)) {
      game::Catch c;
      int angler, used = 0;
      TEST_ASSERT_EQUAL(1, sscanf(line, "c %d%n", &angler, &used));
      c.angler = angler;
      // The rest: "u", "d <drift>", "fix <lat> <lon>", space-separated.
      char rest[200];
      snprintf(rest, sizeof(rest), "%s", line + used);
      for (char* tok = strtok(rest, " "); tok; tok = strtok(nullptr, " ")) {
        if (!strcmp(tok, "u")) c.undone = true;
        else if (!strcmp(tok, "d")) c.drift = (uint16_t)atoi(strtok(nullptr, " "));
        else if (!strcmp(tok, "fix")) {
          c.lat = (float)atof(strtok(nullptr, " "));
          c.lon = (float)atof(strtok(nullptr, " "));
          c.hasFix = true;
        }
      }
      catches.push_back(c);
    } else if (!strncmp(line, "expect ", 7)) {
      expect = line + 7;
    } else if (!strcmp(line, "end")) {
      session.catches = catches.data();
      session.count = (int)catches.size();
      game::Award awards[64];
      int n = game::score(session, awards, 64);
      std::string got = describe(awards, n);
      std::string msg = name + ": got " + got;
      TEST_ASSERT_EQUAL_STRING_MESSAGE(expect.c_str(), got.c_str(), msg.c_str());
      cases++;
    }
  }
  fclose(f);
  TEST_ASSERT_GREATER_THAN(5, cases);
}

static void test_names() {
  TEST_ASSERT_EQUAL_STRING("HOT SPOT", game::name(game::HotSpot));
  TEST_ASSERT_TRUE(game::atSessionEnd(game::SessionWinner));
  TEST_ASSERT_FALSE(game::atSessionEnd(game::Explorer));
}

static void test_distance() {
  // 0.005 degrees of latitude is about 556 m.
  TEST_ASSERT_FLOAT_WITHIN(2, 556, game::distanceM(-37.760, 148.98, -37.765, 148.98));
}

static void test_drifts() {
  game::DriftTracker d;
  TEST_ASSERT_EQUAL(1, d.onCatch());           // the first catch starts drift 1
  d.onTrackPoint(1000, 1.2);                   // drifting
  TEST_ASSERT_EQUAL(1, d.onCatch());
  d.onTrackPoint(1010, 14);                    // a short burst isn't motoring
  d.onTrackPoint(1040, 14);
  d.onTrackPoint(1050, 0.8);
  TEST_ASSERT_EQUAL(1, d.onCatch());
  d.onTrackPoint(1100, 16);                    // a minute at speed is
  d.onTrackPoint(1130, 16);
  d.onTrackPoint(1160, 15);
  d.onTrackPoint(1170, 1.0);
  TEST_ASSERT_EQUAL(2, d.onCatch());
  TEST_ASSERT_EQUAL(2, d.onCatch());
  d.resume(7);                                 // after a restart: a new drift
  TEST_ASSERT_EQUAL(8, d.onCatch());
}

static void test_more_awards_than_room() {
  game::Catch c[3];
  for (int i = 0; i < 3; i++) c[i].angler = 0, c[i].drift = 1;
  game::Session s;
  s.catches = c;
  s.count = 3;
  s.over = true;
  game::Award a[1];
  TEST_ASSERT_EQUAL(2, game::score(s, a, 1));  // Hot Spot and Session Winner; only the first written
  TEST_ASSERT_EQUAL(game::HotSpot, a[0].kind);
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_shared_cases);
  RUN_TEST(test_names);
  RUN_TEST(test_distance);
  RUN_TEST(test_drifts);
  RUN_TEST(test_more_awards_than_room);
  return UNITY_END();
}
