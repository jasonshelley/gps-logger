# Data streams on the card

The logger keeps everything it records on the SD card and never deletes it. The one exception is the app's Start fresh, which moves it all into `/archive/<date-time>/` on the card so it stops syncing ([ble-protocol.md](ble-protocol.md#start-fresh)). Each input has its own **stream**: an append-only set of CSV files, one per UTC day. The phone app reads the streams and works out trips, catches and tracks for itself; nothing in the app or the Bluetooth protocol names these files.

The firmware side is `src/datalog.cpp` (writing), `src/rowcheck.cpp` (paths and the check column) and `src/track_logger.cpp` (what goes in each row).

## Layout

```
/data/track/2026/20261129.csv    GPS points for 29 Nov 2026 (UTC)
/data/track/2026/20261130.csv
/data/events/2026/20261130.csv   button presses, boots, mode changes, ...
/data/events/undated.csv         events from before the GPS gave the time
/data/power/2026/20261130.csv    battery readings
/data/power/undated.csv
/legacy/                         the old gps*.csv logs, after migration
/legacy/uploaded/                the old /uploaded folder's logs
/anglers.txt                     who is on each button (a setting, not data)
```

- A row goes in the file for the **UTC** date of its `time_utc`, so files never split or overlap at a daylight-saving change. The app shows Sydney time.
- A row written before the GPS has given the time since boot goes in that stream's `undated.csv`, with an empty `time_utc`. See [Rows without a time](#rows-without-a-time).
- Each file starts with a header row. Fields have no quoting and there's no trailing comma. An empty field means "not available".
- Files are only ever appended to. Nothing on the logger edits, moves or deletes rows. (The console's bench-only `erase-logs` is the one exception.)

## The check column

Every data row ends with a `check` column: four upper-case hex digits, the CRC-16/CCITT-FALSE of everything before the comma that starts it (polynomial `0x1021`, initial value `0xFFFF`, no reflection, no final XOR; the CRC of `123456789` is `29B1`).

A reader **skips any row whose check doesn't match**, and any line without one (the header). That's how a row damaged by a power cut is caught.

## Power cuts

The logger has a hard power switch, so power can go at any moment.

- **Every row is written to the card as it's logged**: the file is opened, the row appended and the file closed. Switching off loses at most the row being written. A write takes roughly 10–30 ms, so a row is exposed for well under 1% of the time.
- **A half-written last row** can be left behind. The next time the logger opens that file, it sees the file doesn't end in a newline and writes one first, so the damaged row stands alone and fails its check rather than running into the next row.
- **If the card fails**, rows wait in RAM (up to 32; after that the oldest are dropped) and are written when the card comes back.

## Streams

### track

Every fix the GPS sends, about one a second, exactly as it came, whatever its HDOP ([metrics.md](metrics.md#logging)). Track points always have a time.

| Column | Example | Notes |
|---|---|---|
| `time_utc` | `2026-11-30T01:15:02Z` | ISO 8601 UTC |
| `lat` | `-33.865143` | degrees, 6 dp |
| `lon` | `151.209900` | degrees, 6 dp |
| `alt_m` | `12.34` | metres above mean sea level |
| `speed_kmh` | `5.20` | km/h |
| `course_deg` | `123.45` | degrees true |
| `hdop` | `1.2` | |
| `sats_tracked` | `9` | |
| `sats_visible` | `14` | |
| `fix_quality` | `1` | GGA quality: 0 none, 1 GPS, 2 DGPS, … |
| `fix_mode` | `A` | RMC mode: A autonomous, D differential, E estimated, N none |
| `check` | `3F0A` | |

### events

| Column | Example | Notes |
|---|---|---|
| `time_utc` | `2026-11-30T01:20:44Z` | Empty before the GPS gave the time |
| `boot` | `42` | This boot's number. It goes up by one at every power-on and is kept in the chip's NVS, so it survives a card swap. Empty on migrated rows |
| `uptime_ms` | `1834220` | Milliseconds since this boot. Empty on migrated rows |
| `type` | `catch` | See below |
| `button` | `1` | Catch and undo rows: the button, from 1 |
| `person_id` | `3` | Catch and undo rows: the person on that button, a permanent id (see [Anglers](#anglers)) |
| `name` | `Jase` | Catch and undo rows: that person's name at the time |
| `lat`, `lon` | `-33.865143` | Catch rows: where it was caught |
| `fix_age_s` | `2` | Catch rows: how old the fix used for the position was, in seconds. `0` = current. Empty with no fix |
| `detail` | `catch 42:1790112` | Depends on the type. Never has a comma |
| `check` | `A1B2` | |

Firmware a0e22d2 (the first stream firmware) wrote rows without a button (`boot`, `clock`, `anglers`, `mode` and so on) one field short: no empty `name` field. A reader that finds an events row with 10 fields before the check puts an empty `name` back after `person_id`.

| `type` | When | `detail` |
|---|---|---|
| `boot` | At power-on, before anything else | `fw <git commit> reset <ESP reset reason>` |
| `clock` | The first time the GPS sets the clock after a boot | empty. Its `time_utc`, `boot` and `uptime_ms` date every undated row of that boot |
| `anglers` | At boot, and whenever the app or console changes them | Who is on each button: `1:3:Jase:blue\|2:7:Matt:orange` (button:person_id:name:colour) |
| `mode` | Older firmware only: switching between Logging and Transfer | `logging` or `transfer` |
| `home` | The home was set or cleared (app or console; trips and auto-off share it) | `lat lon radius_m`, or `none` |
| `base` | Once a night, between sessions: where the logger spent the night ([game.md](game.md#sessions-and-trips)). Timed at the fix that settled it | `home`, or `lat lon night N`: away from home, N nights at this base so far (2 or more make a trip) |
| `trip_start` | The logger left its base (home, or where it spent the night): a session started ([metrics.md](metrics.md#trips)). Timed at the first fix out past the margin, about 30 s before the row's place in the file | `left home` |
| `trip_end` | It got back to its base: the session ended. Timed at the first fix back inside, about 30 s before the row was written | `back home` |
| `catch` | A catch button pressed | empty |
| `undo` | A catch button held 2 s | The catch it cancels: `catch <boot>:<uptime_ms>` of that catch row. Migrated undos say `catch <time_utc>`, or nothing when that catch had no time (then it's the person's latest catch) |
| `migrated` | After copying old logs into the streams | `files N track N catches N undos N skipped N` |
| `power_off` | Soft power-off: the power button or BOOT held 3 s, auto-off, or a low battery | Why: `power button`, `BOOT button`, `idle at home for 60 min` (`no movement for 120 min` before firmware with the home area), `low battery <mV> mV` (at or below `BATT_SHUTDOWN_MV`, 3300) or `battery flat` (turned on below it) |
| `battery_low` | On battery at or below `BATT_WARN_MV` (3.45 V) for a minute: the "Battery low" notice. Once per pack | empty |
| `charge_start`, `charge_full`, `charge_end` | The logger worked out from the voltage that the cells went on charge, are full, or came off it ([battery-poc.md](battery-poc.md#charging-display)) | The battery voltage then: `3987 mV` |
| `gps_config` | Each time the GPS starts or its features are switched, once the chip has answered ([gps-module.md](gps-module.md)) | `sea on ok; southpan off ok; power_save off ok; chip 00070000`: each switch, then `ok`, `refused` or `no_answer` |
| `power_on` | Turned on with a button (straight after `boot`). A `boot` without it is the battery being plugged in, a reset or a crash | `button` |
| `fw_update` | A firmware update over Bluetooth checked out; the logger restarts into it | `build <N> from <git commit>` (the firmware it replaces) |
| `fw_ok` | The new firmware passed its self-test and is kept | its git commit |
| `fw_rollback` | The new firmware failed its self-test and the logger went back to the old one (written by the old firmware, at its next start) | Why: `self-test: no SD card`, `self-test: no GPS data`, `no self-test pass in 3 starts` |

An undo cancels exactly one catch; the catch row stays. Catches are only ever undone within the same trip on the logger (or, in older firmware, since the last Transfer mode).

### power

A reading every 60 s in both modes, and every 10 s once the battery is at or below `BATT_LOW_MV` (3.5 V), so the data shows closely when the logger browns out. The logger doesn't shut down early on a low battery for now: runs down to empty are what the app learns the battery's volts-to-percent curve from.

| Column | Example | Notes |
|---|---|---|
| `time_utc` | `2026-11-30T01:21:00Z` | Empty before the GPS gave the time |
| `boot` | `42` | |
| `uptime_ms` | `1850012` | |
| `battery_mv` | `3962` | Smoothed voltage at the board's 5V pin. 0 before the first reading |
| `source` | `battery` | `battery` (a Li-ion cell), `external` (USB or a charger, including a charge worked out from the voltage, when `battery_mv` is still the cells'), or `unknown` (no divider fitted) |
| `mode` | `logging` | The load at the time: `transfer` while a phone is connected (in older firmware, in Transfer mode), `logging` otherwise |
| `backlight_pct` | `15` | The backlight level at the time, another part of the load |
| `check` | `0C3D` | |

## Rows without a time

Until the GPS gives the time, the logger doesn't know the date. Rows from then (the `boot` event, early power readings, a catch pressed before the first fix) go in `undated.csv` with their `boot` and `uptime_ms`.

When the clock is set, the logger writes a `clock` event with the time, the boot number and the uptime. A reader dates an undated row of the same boot with:

```
time = clock.time_utc − (clock.uptime_ms − row.uptime_ms) / 1000
```

A boot that never gets GPS time (indoors, say) has no `clock` event, and its undated rows stay undated.

## Anglers

`/anglers.txt` says who is on each button, in button order, one `person_id,name,colour` per line. The app sets it (BLE `SET_ANGLER`); without the file the anglers are Jase (1, blue) and Matt (2, orange).

Each person has a **permanent id**. A catch row records the button, the id and the name at the time, so button 1 can be different people over the years, and renaming someone in the app doesn't split their history. The logger never reuses an id: the next one is kept in NVS. When the anglers are set without ids (BLE protocol v4 and the console), a name that matches a current angler keeps that angler's id and any new name gets a new one.

## The screen's trip

The trip on the logger's screen is the logger's own count, kept in the chip's NVS and carried through switch-offs and syncs ([metrics.md](metrics.md)). It's never rebuilt from the card. The app works out its own trips from the streams.

## Local time and the time zone map

Everything on the card and in the app's database is in UTC. The day in a file's name is a UTC day, so in Sydney `20261227.csv` runs from 11 am on the 27th to 11 am on the 28th in daylight saving. Nobody is shown that day: the app and the logger show dates and times on the clock where they happened, daylight saving included, whatever zone the phone is in.

- **The zone** comes from the position, using a map of the world's zones that both carry (`app/assets/timezones/zones.bin` and the same bytes in `src/tz_map_data.c`). `tools/make_timezones.py` makes both files and describes the format. It's exact to about 600 m in and around Australia and 20 km elsewhere. At sea it's the nearest zone ashore.
- **The app** (`app/lib/core/place_time.dart`) uses one zone for a whole trip, that of its middle, and the `timezone` package for the clock changes. Battery and trip meter dates use the logger's position at the time. When the app itself did something (checked for an update), it's the phone's clock.
- **The replay page, video and TV review** get minutes ahead of UTC at the session's start, so a session running through the 2 or 3 am clock change keeps the time it started with.
- **The logger** (`src/clock.cpp`) uses the zone's rule for the clock, the dates and when a new day starts. It changes zone after 60 fixes in a row in another one, and remembers it while off.
- If a government changes its rules or borders, run the tool again and update the `timezone` package.

The borders are from OpenStreetMap contributors (ODbL), by way of timezone-boundary-builder and timezonefinder.

## Migration from the old logs

The first boot with this firmware copies every old log (`gpsYYYYMMDD.csv` and `gpsnodate.csv`, in `/` and `/uploaded`) into the streams, then moves each file to `/legacy` (or `/legacy/uploaded`). Track rows go to the track stream. Catch and undo rows become events: the name is matched to the current anglers for the button and person id, or kept as just a name when no current angler has it. A `migrated` event records the counts.

If power fails mid-migration, the file being copied stays put and is copied again at the next boot, so some rows can appear twice. Readers key rows by time and person, so duplicates are harmless.

## Size

A track row is about 75 bytes. Logging every second, a 6-hour day is roughly 1.6 MB; a logger left on all day writes about 6.5 MB. Power adds about 70 KB a day. Even an 8 GB card holds many thousands of days.
