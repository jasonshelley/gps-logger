// What the trip strip says when nothing is being saved (src/save_state.h).
//   pio test -e native -f test_save_state

#include <unity.h>

#include "config.h"
#include "save_state.h"

using namespace savestate;

void setUp() {}
void tearDown() {}

static void is(State want, State got) { TEST_ASSERT_EQUAL_INT((int)want, (int)got); }

static void test_state() {
  is(State::Saving, of(true, true, 5000, 6000));
  is(State::Saving, of(true, true, 6001, 6000));  // saved just after 'now' was read
  is(State::NoFix, of(true, true, 0, 6000));      // nothing since boot
  is(State::NoFix, of(true, true, 5000, 5000 + NOT_SAVING_AFTER_MS));
  is(State::NoGps, of(true, false, 5000, 6000));
  is(State::Card, of(false, false, 5000, 6000));  // the card comes first
  is(State::Saving, of(true, true, 0xFFFFFF00u, 100));  // millis() wrapped
}

static void test_strip_text() {
  TEST_ASSERT_NULL(stripText(State::Saving));
  TEST_ASSERT_EQUAL_STRING("NO GPS FIX", stripText(State::NoFix));
  TEST_ASSERT_EQUAL_STRING("NO GPS", stripText(State::NoGps));
  TEST_ASSERT_EQUAL_STRING("NOT SAVING", stripText(State::Card));
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_state);
  RUN_TEST(test_strip_text);
  return UNITY_END();
}
