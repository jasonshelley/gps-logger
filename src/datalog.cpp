#include "datalog.h"

#include "bench.h"

#include <Arduino.h>
#include <Preferences.h>
#include <SD.h>

#include "config.h"
#include "rowcheck.h"
#include "storage.h"

namespace datalog {

static const char* kNames[kStreamCount] = {"track", "events", "power"};

static const char* kHeaders[kStreamCount] = {
    "time_utc,lat,lon,alt_m,speed_kmh,course_deg,hdop,sats_tracked,sats_visible,fix_quality,fix_mode,check\n",
    "time_utc,boot,uptime_ms,type,button,person_id,name,lat,lon,fix_age_s,detail,check\n",
    "time_utc,boot,uptime_ms,battery_mv,source,mode,backlight_pct,check\n",
};

struct Row {
  uint8_t stream;
  time_t utc;
  char text[LOG_ROW_MAX];  // sealed: ends with ",XXXX\n"
};

static Row s_rows[LOG_BUFFER_ROWS];
static uint32_t s_count = 0;
static uint32_t s_dropped = 0;
static bool s_lastWriteOk = true;
static uint32_t s_boot = 0;
static uint32_t s_lastRetryMs = 0;

// The last file checked for a half-written row, per stream. Files are only
// checked the first time this boot that a stream writes to them.
static char s_checked[kStreamCount][40];

// Bulk mode: one file held open.
static bool s_bulk = false;
static File s_bulkFile;
static char s_bulkPath[40] = "";

void begin() {
  Preferences p;
  if (p.begin("logger", false)) {
    s_boot = p.getUInt("boot", 0) + 1;
    p.putUInt("boot", s_boot);
    p.end();
  } else {
    s_boot = 0;  // NVS unavailable: rows still log, with boot 0
  }
  Serial.printf("[data] boot %lu\n", (unsigned long)s_boot);
}

uint32_t bootId() { return s_boot; }
const char* name(Stream s) { return s < kStreamCount ? kNames[s] : "?"; }

static bool mkdirs(const char* dir) {
  // "/data/track/2026": make each level that's missing.
  char part[40];
  size_t n = strlen(dir);
  if (n >= sizeof(part)) return false;
  for (size_t i = 1; i <= n; i++) {
    if (dir[i] == '/' || dir[i] == 0) {
      memcpy(part, dir, i);
      part[i] = 0;
      if (!SD.exists(part) && !SD.mkdir(part)) return false;
    }
  }
  return true;
}

// If the file's last byte isn't a newline (a power cut mid-row), returns true:
// the caller writes a newline first, so the damaged row stands alone and fails
// its check.
static bool needsNewline(const char* path) {
  File r = SD.open(path, FILE_READ);
  if (!r) return false;
  size_t size = r.size();
  bool need = false;
  if (size > 0 && r.seek(size - 1)) need = r.read() != '\n';
  r.close();
  if (need) Serial.printf("[data] %s ended mid-row; closing it off\n", path);
  return need;
}

static File openForAppend(uint8_t s, time_t utc, const char* path) {
  char dir[40];
  if (!rowcheck::streamDir(kNames[s], utc, dir, sizeof(dir)) || !mkdirs(dir)) return File();
  bool fresh = strcmp(s_checked[s], path) != 0;
  bool newline = fresh && SD.exists(path) && needsNewline(path);
  File f = SD.open(path, FILE_APPEND);
  if (!f) return f;
  if (fresh) snprintf(s_checked[s], sizeof(s_checked[s]), "%s", path);
  bool ok = true;
  if (f.size() == 0) ok = f.print(kHeaders[s]) == strlen(kHeaders[s]);
  else if (newline) ok = f.write('\n') == 1;
  if (!ok) f.close();
  return f;
}

// Writes one sealed row. Outside bulk mode the file is opened and closed each
// time: closing is what makes the row safe on the card.
static bool writeRow(const Row& r) {
  char path[40];
  if (!rowcheck::streamPath(kNames[r.stream], r.utc, path, sizeof(path))) return false;
  size_t n = strlen(r.text);
  if (s_bulk) {
    if (!s_bulkFile || strcmp(path, s_bulkPath) != 0) {
      if (s_bulkFile) s_bulkFile.close();
      s_bulkFile = openForAppend(r.stream, r.utc, path);
      if (!s_bulkFile) return false;
      snprintf(s_bulkPath, sizeof(s_bulkPath), "%s", path);
    }
    return s_bulkFile.write((const uint8_t*)r.text, n) == n;
  }
  File f = openForAppend(r.stream, r.utc, path);
  if (!f) return false;
  bool ok = f.write((const uint8_t*)r.text, n) == n;
  f.close();
  return ok;
}

static bool writeQueued() {
  if (s_count == 0) return true;
  if (!storage::ensureMounted(millis())) {
    s_lastWriteOk = false;
    return false;
  }
  uint32_t written = 0;
  bool ok = true;
  while (written < s_count) {
    if (!writeRow(s_rows[written])) {
      ok = false;
      break;
    }
    written++;
  }
  if (written > 0) {
    memmove(&s_rows[0], &s_rows[written], sizeof(Row) * (s_count - written));
    s_count -= written;
  }
  if (!ok) {
    if (s_bulkFile) s_bulkFile.close();
    s_bulkPath[0] = 0;
    storage::markFailed();
  }
  s_lastWriteOk = ok;
  return ok;
}

bool append(Stream s, time_t utc, const char* fields) {
  if (s >= kStreamCount) return false;
  if (s_count == LOG_BUFFER_ROWS) {
    // The card has been out a while: drop the oldest row rather than the newest.
    memmove(&s_rows[0], &s_rows[1], sizeof(Row) * (LOG_BUFFER_ROWS - 1));
    s_count--;
    s_dropped++;
  }
  Row& r = s_rows[s_count];
  r.stream = s;
  r.utc = utc < 0 ? 0 : utc;
  size_t len = strlen(fields);
  if (len >= sizeof(r.text)) len = sizeof(r.text) - 1;
  memcpy(r.text, fields, len);
  r.text[len] = 0;
  if (!rowcheck::seal(r.text, len, sizeof(r.text))) {
    // Too long to seal: cut the row short so it still has a valid check.
    len = sizeof(r.text) - 7;
    r.text[len] = 0;
    rowcheck::seal(r.text, len, sizeof(r.text));
  }
  s_count++;
  // Bench: track rows wait and go to the card 25 at a time, with the file opened once.
  if (bench::batching() && s == Track && s_count < 25) return true;
  if (!bench::batching() || s_count < 2) return writeQueued();
  s_bulk = true;
  bool ok = writeQueued();
  endBulk();
  return ok;
}

void tick(uint32_t nowMs) {
  if (s_count == 0 || nowMs - s_lastRetryMs < 1000 || (bench::batching() && s_lastWriteOk)) return;
  s_lastRetryMs = nowMs;
  writeQueued();
}

void beginBulk() { s_bulk = true; }

void endBulk() {
  if (s_bulkFile) s_bulkFile.close();
  s_bulkPath[0] = 0;
  s_bulk = false;
}

uint32_t queued() { return s_count; }
uint32_t dropped() { return s_dropped; }
bool lastWriteOk() { return s_lastWriteOk; }

}  // namespace datalog
