#pragma once
// Reads the old gps*.csv log files row by row (used only by the migration, migrate.h).

#include <functional>

// Column indexes in the old log CSV:
//   type,time_utc,lat,lon,alt_m,speed_kmh,course_deg,hdop,sats_tracked,
//   sats_visible,fix_quality,fix_mode,fix_age_s,comment
enum LogCol {
  COL_TYPE = 0,
  COL_TIME = 1,
  COL_LAT = 2,
  COL_LON = 3,
  COL_ALT = 4,
  COL_SPEED = 5,
  COL_COURSE = 6,
  COL_HDOP = 7,
  COL_SATS_TRACKED = 8,
  COL_SATS_VISIBLE = 9,
  COL_FIX_QUALITY = 10,
  COL_FIX_MODE = 11,
  COL_FIX_AGE = 12,
  COL_COMMENT = 13,
  LOG_COLS = 14,
};

// Calls fn(fields) for every data row with all LOG_COLS columns. The header
// row is skipped and overlong lines are ignored. Fields are only valid during
// the call. Returns false if the file couldn't be opened.
bool forEachLogRow(const char* path, const std::function<void(char** fields)>& fn);
