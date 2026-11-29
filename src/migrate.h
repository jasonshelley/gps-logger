#pragma once
// One-off migration from the old daily logs (gpsYYYYMMDD.csv and
// gpsnodate.csv in / and /uploaded, one table of track, catch and undo rows)
// to the data streams (docs/data-format.md).
//
// At boot, every old log file is copied into the streams, then moved to
// /legacy (or /legacy/uploaded) so it isn't copied again. Nothing is deleted.
// Track rows go to the track stream; catch and undo rows become events. A catch
// is matched to today's anglers by name for its button and person id; a name
// no angler has now keeps just the name.
//
// If power fails mid-migration, the file being copied stays where it was and
// is copied again from the start at the next boot. That can leave some rows
// twice in the streams; readers key rows by time, so duplicates are harmless.

namespace migrate {

// Runs the migration if there's anything to migrate. Call after
// storage::begin(), anglers::begin() and tracklog::begin().
void run();

}  // namespace migrate
