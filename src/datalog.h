#pragma once
// The data streams on the SD card (docs/data-format.md).
//
// Each input has its own append-only stream: one CSV file per UTC day,
//   /data/<stream>/YYYY/YYYYMMDD.csv
// plus /data/<stream>/undated.csv for rows written before the GPS gave the
// time. Rows are only ever appended; nothing here edits, moves or deletes data.
//
// Every row ends with a check column: the CRC-16 of the rest of the row
// (rowcheck.h), so a reader can skip a row damaged by a power cut. Each row is
// written to the card as soon as it's appended, so switching off loses at most
// the row being written. When a file is opened, a half-written last row left by
// a power cut is closed off with a newline first, so it can't run into the next.
//
// If the card fails, rows wait in RAM (oldest dropped first when full) and are
// written when it comes back.

#include <stddef.h>
#include <stdint.h>
#include <time.h>

namespace datalog {

enum Stream : uint8_t { Track, Events, Power, kStreamCount };

// Reads and bumps the boot number (kept in NVS, so it survives a card swap).
void begin();

// This boot's number: 1 for the first boot with this firmware, then 2, 3, ...
uint32_t bootId();

// "track", "events", "power".
const char* name(Stream s);

// Appends a row. 'utc' picks the day file (0: undated.csv). 'fields' is the
// row's columns, comma-separated, without the check column or a newline.
// Returns false if the row couldn't be written yet (it waits in RAM).
bool append(Stream s, time_t utc, const char* fields);

// Writes rows waiting after a card error. Cheap when there are none.
void tick(uint32_t nowMs);

// Keeps new rows in RAM while something else works on the card's folders (the
// phone's commands), then writes them. Rows keep their order. Up to
// LOG_BUFFER_ROWS wait, which is about a minute of logging.
void hold();
void release();

// Bulk mode, for the one-off migration at boot: keeps the current file open
// between rows instead of opening and closing it for each one. Nothing else may
// touch the card until endBulk().
void beginBulk();
void endBulk();

uint32_t queued();     // rows waiting for the card
uint32_t dropped();    // rows lost because the card was out too long
bool lastWriteOk();

}  // namespace datalog
