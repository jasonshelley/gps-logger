#pragma once
// What each phone has already received, for the Bluetooth sync
// (docs/ble-protocol.md, docs/data-format.md).
//
// The data streams are split into segments: one per stream per day file
// (day 0 = undated.csv). Every phone has its own upload log on the card,
// /data/sync/<phone id>.log, saying how many bytes of each segment it has
// acknowledged. A sync sends each segment's bytes past that point. A new or
// reinstalled app has an empty log, so it gets the whole history.
//
// The log is append-only text, one "<stream> <day> <offset>" line per
// acknowledgement; the last line for a segment wins. It's compacted when it
// gets long.

#include <stddef.h>
#include <stdint.h>

#include <vector>

#include "datalog.h"

namespace syncstore {

struct Segment {
  uint8_t stream;
  uint32_t day;   // YYYYMMDD (UTC), or 0 for undated.csv
  uint32_t size;  // file size when listed
};

// Lists every segment on the card, undated first, then by day, then by stream.
// False if the card couldn't be read. 'unread' counts folders that are there but
// couldn't be listed.
bool listSegments(std::vector<Segment>& out, uint32_t& unread);

// The card path of a segment.
bool segmentPath(uint8_t stream, uint32_t day, char* out, size_t cap);

// Loads the upload log for a phone (16-byte id). An all-zero id means no phone:
// nothing is recorded. False only if the card couldn't be read.
bool openClient(const uint8_t id[16]);
void closeClient();
bool haveClient();

// Reads an archive folder (Start fresh, storage::archiveLogs) in place of
// /data until the next openClient() or closeClient(): 'name' is the folder's
// name under /archive. Only the streams in 'streamMask', and only undated rows
// and days 'fromDay' to 'toDay', are listed. Nothing in the archive is written, so
// acknowledgements last only as long as it's open. False if there's no such folder.
bool openArchive(const char* name, uint32_t fromDay, uint32_t toDay, uint8_t streamMask);

// Bytes of the segment this phone has acknowledged (0 if none).
uint32_t acked(uint8_t stream, uint32_t day);

// Records that the phone has the segment up to 'offset'. False if the card write failed.
bool recordAck(uint8_t stream, uint32_t day, uint32_t offset);

// Forgets the phone's acknowledgements for days fromDay..toDay (inclusive) of
// the streams in 'streamMask' (bit 0 track, 1 events, 2 power), so the next
// sync sends them again. Undated segments are included when fromDay is 0.
// Returns the number of segments forgotten, or -1 if the card write failed.
int forget(uint8_t streamMask, uint32_t fromDay, uint32_t toDay);

}  // namespace syncstore
