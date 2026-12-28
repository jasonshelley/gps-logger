#pragma once
// SD card on the shared SPI bus. Only use it from the main loop task.

#include <Arduino.h>
#include <FS.h>
#include <functional>

#define UPLOADED_DIR "/uploaded"  // the old logs' folder, read only by the migration

namespace storage {

// Mounts the card and prints /readme.txt if there is one. Never blocks for long.
bool begin();
bool mounted();
// Retries the mount at most every few seconds while it's down.
bool ensureMounted(uint32_t nowMs);
// Call after a failed read or write: unmounts so the next ensureMounted() retries.
void markFailed();

// True for root-level log files: gps*.csv.
bool isLogFileName(const char* name);

// Calls fn(name, size) for each file in 'dir' (no subfolders). Names have no path.
// If logOnly, only log files are listed. Returns the number listed, or -1 on error.
int listFiles(const char* dir, bool logOnly, const std::function<void(const char*, size_t)>& fn);

// Calls fn(name, size, isDir) for each entry in 'dir'. Returns the number
// listed, or -1 if the folder couldn't be opened.
int listEntries(const char* dir, const std::function<void(const char*, size_t, bool)>& fn);


// Bench only (the console's erase-logs): deletes 'dir' and everything in it.
// Adds to 'deleted' and 'failed' (files only). A missing folder is fine.
void removeTree(const char* dir, int& deleted, int& failed);

// Start fresh (the app's Settings): moves /data and /legacy into a new folder
// /archive/<UTC date-time> (or /archive/boot<n> before the clock is set), so
// nothing logged so far syncs or shows again but it's still on the card for a
// PC. With 'from' (UTC, 0 for everything), the streams' rows logged from then on
// go back into /data: whole days are moved back, and that day's later rows are
// copied. The folder's path goes in 'out'. False if the card couldn't be
// written; nothing is lost then, but it may all be in the archive.
bool archiveLogs(uint32_t boot, time_t from, char* out, size_t cap);

// Called every so often during the slow jobs here (long folders, archiveLogs), so
// GPS fixes and button presses aren't missed meanwhile. It mustn't touch the card.
void setMeanwhile(void (*fn)());

// Builds an absolute path: "x" -> "/x", "/x" -> "/x".
void absPath(const char* in, char* out, size_t len);

uint64_t totalBytes();
uint64_t usedBytes();

}  // namespace storage
