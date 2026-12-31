#include "syncstore.h"

#include <Arduino.h>
#include <SD.h>

#include <ctype.h>

#include <algorithm>
#include <map>
#include <string>

#include "storage.h"

namespace syncstore {

static const char* kSyncDir = "/data/sync";
static const char* kLiveRoot = "/data";
static const uint8_t kAllStreams = (1 << datalog::kStreamCount) - 1;

static bool s_have = false;
static char s_path[48] = "";
// Where the streams are read from: /data, or an archive's copy of it.
static char s_root[48] = "/data";
static bool s_archive = false;
static uint32_t s_fromDay = 0, s_toDay = UINT32_MAX;
static uint8_t s_mask = kAllStreams;
static std::map<uint64_t, uint32_t> s_acked;  // (stream << 32 | day) -> offset
static uint32_t s_lines = 0;                  // lines in the log file, for compaction

static uint64_t key(uint8_t stream, uint32_t day) { return ((uint64_t)stream << 32) | day; }

static const char* streamName(uint8_t s) { return datalog::name((datalog::Stream)s); }

bool segmentPath(uint8_t stream, uint32_t day, char* out, size_t cap) {
  int n;
  if (day == 0) n = snprintf(out, cap, "%s/%s/undated.csv", s_root, streamName(stream));
  else n = snprintf(out, cap, "%s/%s/%04lu/%08lu.csv", s_root, streamName(stream), (unsigned long)(day / 10000),
                    (unsigned long)day);
  return n > 0 && (size_t)n < cap;
}

// "20261130.csv" -> 20261130, or 0 if it isn't a day file.
static uint32_t dayFromName(const char* name) {
  if (strlen(name) != 12 || strcasecmp(name + 8, ".csv") != 0) return 0;
  uint32_t d = 0;
  for (int i = 0; i < 8; i++) {
    if (name[i] < '0' || name[i] > '9') return 0;
    d = d * 10 + (name[i] - '0');
  }
  return d;
}

bool listSegments(std::vector<Segment>& out, uint32_t& unread) {
  out.clear();
  unread = 0;
  if (!storage::mounted()) return false;
  for (uint8_t s = 0; s < datalog::kStreamCount; s++) {
    if (!(s_mask & (1 << s))) continue;
    char dir[64];
    snprintf(dir, sizeof(dir), "%s/%s", s_root, streamName(s));
    std::vector<std::string> years;
    int n = storage::listEntries(dir, [&](const char* name, size_t size, bool isDir) {
      if (isDir) {
        if (strlen(name) == 4 && isdigit((unsigned char)name[0])) years.emplace_back(name);
      } else if (strcasecmp(name, "undated.csv") == 0) {
        out.push_back({s, 0, (uint32_t)size});
      }
    });
    if (n < 0) {  // this stream has nothing yet, or its folder can't be read
      if (SD.exists(dir)) unread++;
      continue;
    }
    for (const std::string& y : years) {
      char ydir[72];
      snprintf(ydir, sizeof(ydir), "%s/%s", dir, y.c_str());
      int m = storage::listEntries(ydir, [&](const char* name, size_t size, bool isDir) {
        uint32_t d = isDir ? 0 : dayFromName(name);
        if (d && d >= s_fromDay && d <= s_toDay) out.push_back({s, d, (uint32_t)size});
      });
      if (m < 0) unread++;
    }
  }
  std::sort(out.begin(), out.end(), [](const Segment& a, const Segment& b) {
    return a.day != b.day ? a.day < b.day : a.stream < b.stream;
  });
  return true;
}

static void parseLine(char* line) {
  char name[16];
  unsigned long day, off;
  if (sscanf(line, "%15s %lu %lu", name, &day, &off) != 3) return;
  for (uint8_t s = 0; s < datalog::kStreamCount; s++)
    if (strcmp(name, streamName(s)) == 0) s_acked[key(s, (uint32_t)day)] = (uint32_t)off;
  s_lines++;
}

// Rewrites the log with one line per segment.
static void compact() {
  char tmp[52];
  snprintf(tmp, sizeof(tmp), "%s.tmp", s_path);
  File f = SD.open(tmp, FILE_WRITE);
  if (!f) return;
  bool ok = true;
  for (const auto& kv : s_acked) {
    if (kv.second == 0) continue;
    ok &= f.printf("%s %lu %lu\n", streamName((uint8_t)(kv.first >> 32)), (unsigned long)(kv.first & 0xFFFFFFFF),
                   (unsigned long)kv.second) > 0;
  }
  f.close();
  if (!ok) return;
  if (SD.exists(s_path) && !SD.remove(s_path)) return;
  if (SD.rename(tmp, s_path)) s_lines = s_acked.size();
}

bool openClient(const uint8_t id[16]) {
  closeClient();
  bool zero = true;
  for (int i = 0; i < 16; i++) zero &= id[i] == 0;
  if (zero) return true;
  if (!storage::ensureMounted(millis())) return false;
  // 16 bytes of id -> 32 hex digits.
  int n = snprintf(s_path, sizeof(s_path), "%s/", kSyncDir);
  for (int i = 0; i < 16; i++) n += snprintf(s_path + n, sizeof(s_path) - n, "%02x", id[i]);
  snprintf(s_path + n, sizeof(s_path) - n, ".log");

  // An interrupted compaction left the .tmp: use it if the log itself is gone.
  char tmp[52];
  snprintf(tmp, sizeof(tmp), "%s.tmp", s_path);
  if (!SD.exists(s_path) && SD.exists(tmp)) SD.rename(tmp, s_path);

  File f = SD.open(s_path, FILE_READ);
  if (f) {
    char line[64];
    size_t len = 0;
    int c;
    while ((c = f.read()) >= 0) {
      if (c == '\n') {
        line[len] = 0;
        parseLine(line);
        len = 0;
      } else if (len < sizeof(line) - 1) {
        line[len++] = (char)c;
      }
    }
    f.close();  // a last line without a newline was cut off by a power cut: ignore it
  }
  s_have = true;
  if (s_lines > 2 * s_acked.size() + 64) compact();
  Serial.printf("[sync] phone log %s: %u segment(s)\n", s_path, (unsigned)s_acked.size());
  return true;
}

void closeClient() {
  s_have = false;
  s_path[0] = 0;
  s_acked.clear();
  s_lines = 0;
  snprintf(s_root, sizeof(s_root), "%s", kLiveRoot);
  s_archive = false;
  s_fromDay = 0;
  s_toDay = UINT32_MAX;
  s_mask = kAllStreams;
}

bool openArchive(const char* name, uint32_t fromDay, uint32_t toDay, uint8_t streamMask) {
  // One folder's name, as archiveLogs makes them: nothing that could lead elsewhere.
  size_t n = strlen(name);
  if (n == 0 || n > 24) return false;
  for (size_t i = 0; i < n; i++)
    if (!isalnum((unsigned char)name[i]) && name[i] != '-') return false;
  if (!storage::ensureMounted(millis())) return false;
  char root[sizeof(s_root)];
  snprintf(root, sizeof(root), "/archive/%s/data", name);
  if (!SD.exists(root)) return false;
  closeClient();
  snprintf(s_root, sizeof(s_root), "%s", root);
  s_archive = true;
  s_fromDay = fromDay;
  s_toDay = toDay;
  s_mask = streamMask;
  s_have = true;
  return true;
}

bool haveClient() { return s_have; }

uint32_t acked(uint8_t stream, uint32_t day) {
  auto it = s_acked.find(key(stream, day));
  return it == s_acked.end() ? 0 : it->second;
}

static bool appendLine(uint8_t stream, uint32_t day, uint32_t offset) {
  if (s_archive) return true;  // an archive is only read
  if (!SD.exists("/data") && !SD.mkdir("/data")) return false;
  if (!SD.exists(kSyncDir) && !SD.mkdir(kSyncDir)) return false;
  File f = SD.open(s_path, FILE_APPEND);
  if (!f) return false;
  bool ok = f.printf("%s %lu %lu\n", streamName(stream), (unsigned long)day, (unsigned long)offset) > 0;
  f.close();
  if (ok) s_lines++;
  return ok;
}

bool recordAck(uint8_t stream, uint32_t day, uint32_t offset) {
  if (!s_have) return false;
  if (!appendLine(stream, day, offset)) {
    storage::markFailed();
    return false;
  }
  s_acked[key(stream, day)] = offset;
  return true;
}

int forget(uint8_t mask, uint32_t fromDay, uint32_t toDay) {
  if (!s_have) return 0;
  int n = 0;
  for (auto& kv : s_acked) {
    uint8_t s = (uint8_t)(kv.first >> 32);
    uint32_t d = (uint32_t)(kv.first & 0xFFFFFFFF);
    if (!(mask & (1 << s)) || d < fromDay || d > toDay || kv.second == 0) continue;
    if (!appendLine(s, d, 0)) {
      storage::markFailed();
      return -1;
    }
    kv.second = 0;
    n++;
  }
  return n;
}

}  // namespace syncstore
