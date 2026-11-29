#include "migrate.h"

#include <Arduino.h>
#include <SD.h>

#include <algorithm>
#include <string>
#include <vector>

#include "anglers.h"
#include "clock.h"
#include "config.h"
#include "datalog.h"
#include "log_reader.h"
#include "storage.h"
#include "track_logger.h"

namespace migrate {

static const char* kLegacyDir = "/legacy";
static const char* kLegacyUploadedDir = "/legacy/uploaded";

struct Counts {
  uint32_t files = 0, track = 0, catches = 0, undos = 0, skipped = 0;
};

static void join(std::string& row, const char* s) {
  row += s;
  row += ',';
}

// Copies one old file's rows into the streams.
static bool copyFile(const char* path, Counts& c) {
  return forEachLogRow(path, [&c](char** f) {
    time_t utc = *f[COL_TIME] ? clk::parseIsoUtc(f[COL_TIME]) : 0;
    std::string row;
    row.reserve(LOG_ROW_MAX);
    if (strcmp(f[COL_TYPE], "track") == 0) {
      if (utc == 0 || !*f[COL_LAT] || !*f[COL_LON]) {
        c.skipped++;
        return;
      }
      // time_utc,lat,lon,alt_m,speed_kmh,course_deg,hdop,sats_tracked,sats_visible,fix_quality,fix_mode
      const int cols[] = {COL_TIME, COL_LAT, COL_LON, COL_ALT, COL_SPEED, COL_COURSE, COL_HDOP,
                          COL_SATS_TRACKED, COL_SATS_VISIBLE, COL_FIX_QUALITY, COL_FIX_MODE};
      for (int col : cols) join(row, f[col]);
      row.pop_back();
      datalog::append(datalog::Track, utc, row.c_str());
      c.track++;
      return;
    }
    // Events: time_utc,boot,uptime_ms,type,button,person_id,name,lat,lon,fix_age_s,detail
    // Migrated rows have no boot or uptime.
    char name[ANGLER_NAME_MAX + 2];
    char detail[32] = "";
    const char* type;
    bool isCatch = strcmp(f[COL_TYPE], "catch") == 0;
    if (isCatch && anglers::parseCatch(f[COL_COMMENT], name, sizeof(name))) {
      type = "catch";
      c.catches++;
    } else if (strcmp(f[COL_TYPE], "undo") == 0) {
      time_t catchUtc;
      if (!anglers::parseUndo(f[COL_COMMENT], name, sizeof(name), catchUtc)) {
        c.skipped++;
        return;
      }
      // An old undo names its catch by time ("catch 2026-11-20T03:12:44Z"), or by
      // nothing when that catch had no time: the person's latest catch.
      if (catchUtc) {
        char iso[24];
        clk::formatIsoUtc(catchUtc, iso, sizeof(iso));
        snprintf(detail, sizeof(detail), "catch %s", iso);
      }
      type = "undo";
      c.undos++;
    } else {
      c.skipped++;
      return;
    }
    int a = anglers::find(name);
    char num[12];
    join(row, f[COL_TIME]);
    join(row, "");  // boot
    join(row, "");  // uptime_ms
    join(row, type);
    if (a >= 0) {
      snprintf(num, sizeof(num), "%d", a + 1);
      join(row, num);
      snprintf(num, sizeof(num), "%u", anglers::get(a).id);
      join(row, num);
    } else {
      join(row, "");
      join(row, "");
    }
    join(row, name);
    join(row, isCatch ? f[COL_LAT] : "");
    join(row, isCatch ? f[COL_LON] : "");
    join(row, isCatch ? f[COL_FIX_AGE] : "");
    row += detail;
    datalog::append(datalog::Events, utc, row.c_str());
  });
}

static bool moveToLegacy(const char* src, const char* dir, const char* name) {
  if (!SD.exists(kLegacyDir) && !SD.mkdir(kLegacyDir)) return false;
  if (!SD.exists(dir) && !SD.mkdir(dir)) return false;
  char dst[64];
  snprintf(dst, sizeof(dst), "%s/%s", dir, name);
  // Already there (shouldn't happen): keep both, with a number on the new one.
  for (int i = 1; SD.exists(dst) && i < 100; i++) snprintf(dst, sizeof(dst), "%s/%d-%s", dir, i, name);
  return SD.rename(src, dst);
}

void run() {
  if (!storage::mounted()) return;
  // Each file: { folder it's in, name }. A day's /uploaded part is older than its root part.
  std::vector<std::pair<std::string, std::string>> files;
  storage::listFiles(UPLOADED_DIR, true, [&](const char* n, size_t) { files.emplace_back("0" UPLOADED_DIR, n); });
  storage::listFiles("/", true, [&](const char* n, size_t) { files.emplace_back("1/", n); });
  if (files.empty()) return;
  // By name (so by date, gpsnodate.csv last), then /uploaded before /.
  std::sort(files.begin(), files.end(), [](const auto& a, const auto& b) {
    return a.second != b.second ? a.second < b.second : a.first < b.first;
  });

  Serial.printf("[migrate] %u old log file(s) to copy into the data streams\n", (unsigned)files.size());
  uint32_t started = millis();
  Counts c;
  for (const auto& file : files) {
    bool uploaded = file.first[0] == '0';
    char path[64];
    snprintf(path, sizeof(path), "%s/%s", uploaded ? UPLOADED_DIR : "", file.second.c_str());
    datalog::beginBulk();
    bool ok = copyFile(path, c);
    datalog::endBulk();
    if (!ok || datalog::queued() > 0) {
      Serial.printf("[migrate] couldn't copy %s; will try again at the next boot\n", path);
      break;
    }
    if (!moveToLegacy(path, uploaded ? kLegacyUploadedDir : kLegacyDir, file.second.c_str())) {
      Serial.printf("[migrate] copied %s but couldn't move it to %s\n", path, kLegacyDir);
      break;
    }
    c.files++;
  }
  char detail[96];
  snprintf(detail, sizeof(detail), "files %lu track %lu catches %lu undos %lu skipped %lu",
           (unsigned long)c.files, (unsigned long)c.track, (unsigned long)c.catches, (unsigned long)c.undos,
           (unsigned long)c.skipped);
  Serial.printf("[migrate] %s (%lu ms)\n", detail, (unsigned long)(millis() - started));
  tracklog::logEvent("migrated", detail, millis());
}

}  // namespace migrate
