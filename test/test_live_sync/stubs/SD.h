#pragma once
// A card in memory. It charges the pretend clock for its work, and counts what
// FatFs wouldn't forgive: writing, moving or deleting a file that's open.
#include "FS.h"

#define CARD_NONE 0

struct FakeSD {
  bool begin(int, int, int);
  void end();
  int cardType() { return 1; }
  uint64_t totalBytes() { return 1ull << 34; }
  uint64_t usedBytes() { return 1ull << 20; }
  bool exists(const char* p);
  bool mkdir(const char* p);
  bool rmdir(const char* p);
  bool remove(const char* p);
  bool rename(const char* from, const char* to);
  File open(const char* p, const char* mode = "r");
};
extern FakeSD SD;
