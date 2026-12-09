#include "storage.h"

#include <SD.h>
#include <SPI.h>

#include <string>
#include <vector>

#include "clock.h"
#include "config.h"

namespace storage {

static bool s_mounted = false;
static uint32_t s_lastAttemptMs = 0;
static const uint32_t kRetryMs = 5000;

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

bool archiveLogs(uint32_t boot, char* out, size_t cap) {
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
