// Native unit tests for the Transfer screen's bar (src/sync_progress.h).
//   pio test -e native -f test_sync_progress

#include <unity.h>

#include "sync_progress.h"

void setUp() {}
void tearDown() {}

// Sends one piece in 240-byte chunks, checking the bar never goes back.
static void send(SyncProgress& p, uint32_t bytes, int& last) {
  p.pieceStarted();
  for (uint32_t at = 0; at < bytes; at += 240) {
    p.pieceSent(bytes - at < 240 ? bytes - at : 240);
    TEST_ASSERT_GREATER_OR_EQUAL_INT(last, p.permille());
    last = p.permille();
  }
}

static void test_a_track_in_many_pieces_climbs_once() {
  SyncProgress p;
  p.start(5 * 65536 + 1000);
  int last = 0;
  for (int i = 0; i < 5; i++) {
    send(p, 65536, last);
    p.pieceAcked();
    TEST_ASSERT_LESS_THAN_INT(1000, p.permille());
  }
  send(p, 1000, last);
  p.pieceAcked();
  TEST_ASSERT_EQUAL_INT(1000, p.permille());
}

static void test_a_piece_sent_again_counts_once() {
  SyncProgress p;
  p.start(2000);
  int last = 0;
  send(p, 1000, last);
  last = 0;  // not confirmed: it goes again
  send(p, 1000, last);
  p.pieceAcked();
  TEST_ASSERT_EQUAL_INT(500, p.permille());
}

static void test_rows_logged_during_the_sync_are_added() {
  SyncProgress p;
  p.start(1000);
  p.grew(60);
  int last = 0;
  send(p, 1060, last);
  p.pieceAcked();
  TEST_ASSERT_EQUAL_INT(1000, p.permille());
  TEST_ASSERT_EQUAL_UINT32(1060, (uint32_t)p.sent());
}

static void test_nothing_to_send_is_empty() {
  SyncProgress p;
  p.start(0);
  TEST_ASSERT_EQUAL_INT(0, p.permille());
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_a_track_in_many_pieces_climbs_once);
  RUN_TEST(test_a_piece_sent_again_counts_once);
  RUN_TEST(test_rows_logged_during_the_sync_are_added);
  RUN_TEST(test_nothing_to_send_is_empty);
  return UNITY_END();
}
