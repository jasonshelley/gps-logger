#pragma once
// Start fresh from a moment (docs/ble-protocol.md, "Start fresh"): which rows of
// a stream file were logged from then on. No Arduino or SD code, so it's tested
// on the host (test/test_log_split).

#include <ctype.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include <set>
#include <string>
#include <vector>

namespace logsplit {

// Boots that got GPS time from the moment on: their undated rows are kept.
using Boots = std::set<unsigned long>;

// The boot number of an events row that says when the clock was set, or false.
// "2026-12-28T01:02:03Z,42,1000,clock,..." -> 42.
inline bool clockBoot(const std::string& row, unsigned long& boot) {
  size_t a = row.find(',');
  if (a == std::string::npos || a == 0) return false;
  size_t b = row.find(',', a + 1);
  size_t c = b == std::string::npos ? b : row.find(',', b + 1);
  if (c == std::string::npos || row.compare(c, 7, ",clock,") != 0) return false;
  boot = strtoul(row.c_str() + a + 1, nullptr, 10);
  return true;
}

// Keeps the rows of a day file from 'iso' ("YYYY-MM-DDTHH:MM:SSZ") on. Rows are
// in the order they were logged, so from the first such row everything stays.
struct From {
  explicit From(const char* iso) : iso(iso) {}
  bool operator()(const std::string& row) {
    if (!on) on = row.size() > 20 && isdigit((unsigned char)row[0]) && row.compare(0, 20, iso) >= 0;
    return on;
  }
  std::string iso;
  bool on = false;
};

// Keeps the rows of undated.csv (",<boot>,...") from the given boots.
struct FromBoots {
  explicit FromBoots(const Boots& boots) : boots(boots) {}
  bool operator()(const std::string& row) const {
    return row.size() > 1 && row[0] == ',' && boots.count(strtoul(row.c_str() + 1, nullptr, 10)) > 0;
  }
  const Boots& boots;
};

// Reads 'in' row by row and writes the header and the rows that keep(row) wants
// to 'out'. 'in' has read(uint8_t*, size_t) -> bytes, 0 at the end; 'out' has
// write(const uint8_t*, size_t) -> bytes written. 'each' sees every row kept.
// 'kept' counts them. False if a write came up short.
template <typename In, typename Out, typename Keep, typename Each>
bool copyRows(In& in, Out& out, Keep keep, Each each, uint32_t& kept) {
  std::vector<uint8_t> buf(2048);
  std::string line, pending;
  pending.reserve(4096);
  bool first = true;
  kept = 0;
  auto flush = [&]() {
    bool ok = pending.empty() || out.write((const uint8_t*)pending.data(), pending.size()) == pending.size();
    pending.clear();
    return ok;
  };
  auto take = [&]() {
    bool header = first && line.compare(0, 9, "time_utc,") == 0;
    first = false;
    if (header) {
      pending += line;
    } else if (keep(line)) {
      pending += line;
      kept++;
      each(line);
    }
    line.clear();
    return pending.size() < 3000 || flush();
  };
  for (;;) {
    int n = (int)in.read(buf.data(), buf.size());
    if (n <= 0) break;
    for (int i = 0; i < n; i++) {
      line += (char)buf[i];
      if (buf[i] == '\n' && !take()) return false;
    }
  }
  if (!line.empty() && !take()) return false;  // a last row cut off by a power cut stays as it is
  return flush();
}

}  // namespace logsplit
