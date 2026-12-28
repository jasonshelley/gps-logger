#pragma once
// How far a whole sync has got, for the Transfer screen's bar. A sync goes out
// in many pieces (a day's track is cut every 64 KB); this adds them up, so the
// bar climbs once from 0 to 100% however many there are.
//
// No Arduino code, so it runs in the host tests (test/test_sync_progress).

#include <stdint.h>

struct SyncProgress {
  uint64_t total = 0;  // bytes this sync has to send
  uint64_t acked = 0;  // bytes of it the phone has confirmed
  uint32_t piece = 0;  // bytes sent of the piece now going out, not confirmed yet

  void start(uint64_t bytes) {
    total = bytes;
    acked = 0;
    piece = 0;
  }
  // A piece starts, or starts again because the phone didn't confirm it.
  void pieceStarted() { piece = 0; }
  void pieceSent(uint32_t bytes) { piece += bytes; }
  void pieceAcked() {
    acked += piece;
    piece = 0;
  }
  // Rows logged since the sync started.
  void grew(uint32_t bytes) { total += bytes; }

  uint64_t sent() const { return acked + piece; }
  int permille() const {
    if (!total) return 0;
    uint64_t p = sent() * 1000 / total;
    return p > 1000 ? 1000 : (int)p;
  }
};
