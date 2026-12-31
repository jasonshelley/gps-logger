#include "storage.h"

#include <SD.h>
#include <SPI.h>

#include <string>
#include <vector>

#include "clock.h"
#include "config.h"
#include "log_split.h"

namespace storage {

static bool s_mounted = false;
static uint32_t s_lastAttemptMs = 0;
static const uint32_t kRetryMs = 5000;

static void (*s_meanwhile)() = nullptr;
void setMeanwhile(void (*fn)()) { s_meanwhile = fn; }
static void meanwhile() {
  if (s_meanwhile) s_meanwhile();
}

static bool mount() {
  s_lastAttemptMs = millis();
  if (!SD.begin(PIN_SD_CS, SPI, SD_SPI_HZ)) {
    Serial.println("[sd] mount failed");
    SD.end();
    s_mounted = false;
    return false;
  }
  if (SD.cardType() == CARD_NONE) {
    Serial.println("[sd] no card");
    SD.end();
    s_mounted = false;
    return false;
  }
  s_mounted = true;
  Serial.printf("[sd] mounted, %llu MB, %llu MB used\n", SD.totalBytes() >> 20,
                SD.usedBytes() >> 20);
  return true;
}

bool begin() {
  if (!mount()) return false;
  File f = SD.open("/readme.txt", FILE_READ);
  if (f) {
    Serial.println("[sd] readme.txt:");
    uint8_t buf[64];
    size_t n;
    while ((n = f.read(buf, sizeof(buf))) > 0) Serial.write(buf, n);
    Serial.println();
    f.close();
  }
  return true;
}

bool mounted() { return s_mounted; }

bool ensureMounted(uint32_t nowMs) {
  if (s_mounted) return true;
  if (nowMs - s_lastAttemptMs < kRetryMs) return false;
  return mount();
}

void markFailed() {
  if (!s_mounted) return;
  Serial.println("[sd] I/O error, will remount");
  SD.end();
  s_mounted = false;
  s_lastAttemptMs = millis();
}

bool isLogFileName(const char* name) {
  size_t n = strlen(name);
  return n > 7 && strncasecmp(name, "gps", 3) == 0 && strcasecmp(name + n - 4, ".csv") == 0;
}

static const char* baseName(const char* path) {
  const char* slash = strrchr(path, '/');
  return slash ? slash + 1 : path;
}

int listFiles(const char* dir, bool logOnly, const std::function<void(const char*, size_t)>& fn) {
  if (!s_mounted) return -1;
  File root = SD.open(dir);
  if (!root || !root.isDirectory()) {
    if (root) root.close();
    return -1;
  }
  int count = 0;
  for (File e = root.openNextFile(); e; e = root.openNextFile()) {
    if (!e.isDirectory()) {
      const char* name = baseName(e.name());
      if (!logOnly || isLogFileName(name)) {
        fn(name, e.size());
        count++;
      }
    }
    e.close();
  }
  root.close();
  return count;
}

int listEntries(const char* dir, const std::function<void(const char*, size_t, bool)>& fn) {
  if (!s_mounted) return -1;
  File root = SD.open(dir);
  if (!root || !root.isDirectory()) {
    if (root) root.close();
    return -1;
  }
  int count = 0;
  for (File e = root.openNextFile(); e; e = root.openNextFile()) {
    fn(baseName(e.name()), e.isDirectory() ? 0 : e.size(), e.isDirectory());
    count++;
    e.close();
    if (count % 8 == 0) meanwhile();
  }
  root.close();
  return count;
}

void removeTree(const char* dir, int& deleted, int& failed) {
  if (!s_mounted) return;
  File root = SD.open(dir);
  if (!root) return;
  if (!root.isDirectory()) {
    root.close();
    return;
  }
  // Collect the names first: deleting while walking the folder isn't safe.
  std::vector<std::pair<std::string, bool>> entries;
  for (File e = root.openNextFile(); e; e = root.openNextFile()) {
    entries.emplace_back(baseName(e.name()), e.isDirectory());
    e.close();
  }
  root.close();
  for (const auto& e : entries) {
    std::string path = std::string(dir) + "/" + e.first;
    if (e.second) {
      removeTree(path.c_str(), deleted, failed);
    } else if (SD.remove(path.c_str())) {
      deleted++;
    } else {
      failed++;
      Serial.printf("[sd] couldn't delete %s\n", path.c_str());
    }
  }
  if (!SD.rmdir(dir)) Serial.printf("[sd] couldn't remove %s\n", dir);
}

// An open file as log_split.h reads it, keeping up with everything else as it goes.
struct RowSource {
  File& f;
  uint32_t reads = 0;
  int read(uint8_t* b, size_t n) {
    if (++reads % 4 == 0) {
      meanwhile();
      delay(1);
    }
    return f.read(b, n);
  }
};

// Copies the rows keep() wants from one stream file to a new one, and notes the
// boots whose clock was set in them. No rows, no file.
template <typename Keep>
static bool copyLogRows(const std::string& from, const std::string& to, Keep keep, logsplit::Boots* boots) {
  File in = SD.open(from.c_str(), FILE_READ);
  if (!in) return !SD.exists(from.c_str());
  File out = SD.open(to.c_str(), FILE_WRITE);
  if (!out) {
    in.close();
    return false;
  }
  RowSource src{in};
  uint32_t kept = 0;
  bool ok = logsplit::copyRows(src, out, keep, [&](const std::string& row) {
    unsigned long b;
    if (boots && logsplit::clockBoot(row, b)) boots->insert(b);
  }, kept);
  in.close();
  out.close();
  if (ok && kept == 0) SD.remove(to.c_str());
  return ok;
}

// Puts what the streams logged from 'from' on back from 'archive' into /data.
static bool restoreFrom(const std::string& archive, time_t from) {
  struct tm tm;
  gmtime_r(&from, &tm);
  char iso[24], day[16];
  strftime(iso, sizeof(iso), "%Y-%m-%dT%H:%M:%SZ", &tm);
  strftime(day, sizeof(day), "%Y%m%d.csv", &tm);
  auto dir = [](const std::string& d) { return SD.exists(d.c_str()) || SD.mkdir(d.c_str()); };
  if (!dir("/data")) return false;
  bool ok = true;
  logsplit::Boots boots;
  // Events first: they say which boots' undated rows are from after the moment.
  for (const char* stream : {"events", "track", "power"}) {
    logsplit::Boots* note = strcmp(stream, "events") == 0 ? &boots : nullptr;
    std::string src = archive + "/data/" + stream, dst = std::string("/data/") + stream;
    if (!SD.exists(src.c_str())) continue;
    if (!dir(dst)) return false;
    std::vector<std::string> years;
    listEntries(src.c_str(), [&](const char* name, size_t, bool isDir) {
      if (isDir) years.emplace_back(name);
    });
    for (const std::string& y : years) {
      std::vector<std::string> days;
      listEntries((src + "/" + y).c_str(), [&](const char* name, size_t, bool isDir) {
        if (!isDir && strlen(name) == 12 && strcmp(name, day) >= 0) days.emplace_back(name);
      });
      if (days.empty()) continue;
      if (!dir(dst + "/" + y)) return false;
      for (const std::string& d : days) {
        std::string a = src + "/" + y + "/" + d, b = dst + "/" + y + "/" + d;
        // Later days hold nothing older, but events are read through for the clocks.
        if (d == day || note) ok &= copyLogRows(a, b, logsplit::From(iso), note);
        else ok &= SD.rename(a.c_str(), b.c_str());
      }
    }
    if (!boots.empty()) ok &= copyLogRows(src + "/undated.csv", dst + "/undated.csv", logsplit::FromBoots(boots), nullptr);
  }
  Serial.printf("[sd] kept what was logged from %s: %s\n", iso, ok ? "ok" : "failed");
  return ok;
}

bool archiveLogs(uint32_t boot, time_t from, char* out, size_t cap) {
  if (!s_mounted) return false;
  if (!SD.exists("/archive") && !SD.mkdir("/archive")) return false;
  char base[40];
  if (clk::isSet()) {
    time_t t = clk::now();
    struct tm tm;
    gmtime_r(&t, &tm);
    snprintf(base, sizeof(base), "/archive/%04d%02d%02d-%02d%02d%02d", tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday,
             tm.tm_hour, tm.tm_min, tm.tm_sec);
  } else {
    snprintf(base, sizeof(base), "/archive/boot%lu", (unsigned long)boot);
  }
  snprintf(out, cap, "%s", base);
  for (int n = 2; SD.exists(out) && n < 100; n++) snprintf(out, cap, "%s-%d", base, n);
  if (!SD.mkdir(out)) return false;
  bool ok = true;
  for (const char* dir : {"/data", "/legacy"}) {
    if (!SD.exists(dir)) continue;
    std::string to = std::string(out) + dir;
    if (SD.rename(dir, to.c_str())) {
      Serial.printf("[sd] %s -> %s\n", dir, to.c_str());
    } else {
      Serial.printf("[sd] couldn't move %s to %s\n", dir, to.c_str());
      ok = false;
    }
  }
  if (ok && from > 0) ok = restoreFrom(out, from);
  return ok;
}

void absPath(const char* in, char* out, size_t len) {
  if (in[0] == '/')
    snprintf(out, len, "%s", in);
  else
    snprintf(out, len, "/%s", in);
}

uint64_t totalBytes() { return s_mounted ? SD.totalBytes() : 0; }
uint64_t usedBytes() { return s_mounted ? SD.usedBytes() : 0; }

}  // namespace storage
