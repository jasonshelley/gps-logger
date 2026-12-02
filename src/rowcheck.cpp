#include "rowcheck.h"

#include <stdio.h>
#include <string.h>

namespace rowcheck {

uint16_t crc16(const char* s, size_t n) {
  uint16_t crc = 0xFFFF;
  for (size_t i = 0; i < n; i++) {
    crc ^= (uint16_t)((uint8_t)s[i]) << 8;
    for (int b = 0; b < 8; b++) crc = (crc & 0x8000) ? (uint16_t)((crc << 1) ^ 0x1021) : (uint16_t)(crc << 1);
  }
  return crc;
}

size_t seal(char* buf, size_t len, size_t cap) {
  // ",XXXX\n" plus the NUL.
  if (len + 7 > cap) return 0;
  uint16_t c = crc16(buf, len);
  snprintf(buf + len, cap - len, ",%04X\n", (unsigned)c);
  return len + 6;
}

static int hexVal(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  return -1;
}

bool verify(const char* line, size_t len) {
  if (len && line[len - 1] == '\r') len--;
  if (len < 5 || line[len - 5] != ',') return false;
  uint16_t want = 0;
  for (size_t i = len - 4; i < len; i++) {
    int v = hexVal(line[i]);
    if (v < 0) return false;
    want = (uint16_t)((want << 4) | v);
  }
  return crc16(line, len - 5) == want;
}

// UTC calendar date from Unix seconds (Howard Hinnant's civil_from_days), so
// this file needs no gmtime_r, which some Windows compilers lack.
static void utcDate(time_t utc, int& y, int& m, int& d) {
  long long z = (long long)utc / 86400 + 719468;
  long long era = (z >= 0 ? z : z - 146096) / 146097;
  long long doe = z - era * 146097;
  long long yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
  long long doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
  long long mp = (5 * doy + 2) / 153;
  d = (int)(doy - (153 * mp + 2) / 5 + 1);
  m = (int)(mp < 10 ? mp + 3 : mp - 9);
  y = (int)(yoe + era * 400 + (m <= 2 ? 1 : 0));
}

bool streamDir(const char* stream, time_t utc, char* out, size_t cap) {
  int n;
  if (utc <= 0) {
    n = snprintf(out, cap, "/data/%s", stream);
  } else {
    int y, m, d;
    utcDate(utc, y, m, d);
    n = snprintf(out, cap, "/data/%s/%04d", stream, y);
  }
  return n > 0 && (size_t)n < cap;
}

bool streamPath(const char* stream, time_t utc, char* out, size_t cap) {
  int n;
  if (utc <= 0) {
    n = snprintf(out, cap, "/data/%s/undated.csv", stream);
  } else {
    int y, m, d;
    utcDate(utc, y, m, d);
    n = snprintf(out, cap, "/data/%s/%04d/%04d%02d%02d.csv", stream, y, y, m, d);
  }
  return n > 0 && (size_t)n < cap;
}

}  // namespace rowcheck
