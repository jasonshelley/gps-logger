# Bluetooth LE sync protocol

Version 5. The firmware side is in `src/ble_transfer.cpp` and `src/syncstore.cpp`. The phone side is the Android app in `app/`.

Versions 5 and 6 sync the **data streams** ([data-format.md](data-format.md)). The phone tells the logger who it is, and the logger sends every byte that phone hasn't acknowledged yet, in resumable pieces. The logger keeps an upload log per phone and never deletes data, so a new or reinstalled app gets the whole history. Nothing in the protocol names a file. Versions 1–4 (whole-file LIST/GET/CONFIRM with files moved to `/uploaded`, the app-reset trip meter, and ERASE_LOGS) are gone; see [Version history](#version-history).

The logger is a GATT server that advertises once a second whenever it's on, as `GPS Logger`. One phone can connect at a time. There's no pairing or bonding: anyone nearby with the app can sync. It lets go of a phone that has said nothing for 5 minutes.

It goes on recording while a phone is connected, so today's files grow under a sync. Each sync covers what was on the card when the logger listed it (at STATUS, or the first SYNC), so it always ends; rows added since come in the next. While a command works on the card's folders (Start fresh, say), new rows wait in memory and are written when it's done.

Firmware on version 5 advertises only in Transfer mode (BOOT held for 2 s) and records nothing there.

## Service and characteristics

| Role | UUID | Properties |
|---|---|---|
| Service | `1f5f0001-56c8-49fb-9d0c-055269d0a2e3` | Primary, and named in the advertisement so the app can filter on it |
| RX: commands from the phone | `1f5f0002-56c8-49fb-9d0c-055269d0a2e3` | Write, Write Without Response. Up to 244 bytes (OTA_DATA fills a write; every other command is under 96) |
| TX: events and data to the phone | `1f5f0003-56c8-49fb-9d0c-055269d0a2e3` | Notify. Up to 245 bytes |

The advertisement carries the flags and the 128-bit service UUID; the name goes in the scan response.

The logger asks for an ATT MTU of 247. Data goes in chunks of `MTU − 8` bytes, capped at 240: 3 bytes are the ATT header and 5 are the DATA header. With the default MTU of 23 it still works, at 15 bytes per chunk. Every other event fits in 20 bytes, except INFO.

## Message format

Every message starts with a one-byte opcode. Integers are unsigned little-endian. Names are ASCII, aren't null-terminated, and run to the end of the message.

- **stream**: 0 track, 1 events, 2 power.
- **day**: a UTC date as the number YYYYMMDD (20261130 is `0x0135290A`), or 0 for that stream's undated rows.
- A **segment** is one stream's rows for one day: the bytes of that day's CSV file, header row included. Segments only ever grow at the end.

### Commands (phone → RX)

| Op | Name | Payload | Reply |
|---|---|---|---|
| `0x01` | HELLO | `phone_id` (16 bytes) | HELLO |
| `0x05` | ABORT | none | none. Stops the piece being sent |
| `0x09` | GET_ANGLERS | none | one PERSON per angler |
| `0x0A` | SET_ANGLER | `index:u8`, `count:u8`, `colour:u8`, `name` | the v4 form, without a person id. See [Anglers](#anglers) |
| `0x10` | STATUS | none | one STREAM per stream, then STATUS_END |
| `0x11` | SYNC | none | the next piece (SEGMENT, DATA ..., SEGMENT_END), or SYNC_DONE |
| `0x12` | ACK | `stream:u8`, `day:u32`, `end:u32`, `crc:u32` | ACKED, or ERROR |
| `0x13` | FETCH | `streams:u8` (bit mask), `from_day:u32`, `to_day:u32` | FETCHED |
| `0x14` | INFO | none | INFO |
| `0x15` | SET_PERSON | `index:u8`, `count:u8`, `colour:u8`, `person_id:u16`, `name` | nothing until the last one; then one PERSON per angler, or ERROR |
| `0x16` | GET_HOME | none | HOME |
| `0x17` | SET_HOME | `lat_e7:i32`, `lon_e7:i32`, `radius_m:u16` (0 clears the home) | HOME, or ERROR 14. See [Home](#home) |
| `0x18` | GET_DEMO | none | DEMO |
| `0x19` | SET_DEMO | `on:u8` (1 on, 0 off) | DEMO. See [Demo mode](#demo-mode) |
| `0x1A` | START_FRESH | the ASCII word `FRESH`, then optionally `from:u32` (UTC seconds) | FRESH, or ERROR 15 or 5. See [Start fresh](#start-fresh) |
| `0x1B` | GET_GPS | none | GPS |
| `0x1C` | SET_GPS | `flags:u8` (bit 0 at sea, 1 SouthPAN, 2 power save) | GPS, or ERROR 16. See [GPS features](#gps-features) |
| `0x1D` | ARCHIVES | none | ARCHIVE for each, then ARCHIVES_END. See [Archives](#archives) |
| `0x1E` | OPEN_ARCHIVE | `from_day:u32`, `to_day:u32`, `streams:u8`, then the folder's name | ARCHIVE_OPEN, or ERROR 17 |
| `0x1F` | SCREEN | none to read, or `bright:u8`, `dim:u8` to set (percent) | SCREEN, or ERROR 18. See [Screen levels](#screen-levels) |
| `0x20` | FW_INFO | none | FW_INFO |
| `0x21` | OTA_BEGIN | `size:u32`, `build:u32`, `flags:u8` (bit 0: allow an older build) | OTA_READY, or ERROR. See [Firmware updates](#firmware-updates) |
| `0x22` | OTA_DATA | `offset:u32`, then bytes | OTA_ACK every 2048 bytes and at the end, or ERROR |
| `0x23` | OTA_END | the signature (DER, up to 72 bytes) | OTA_DONE, then the logger restarts; or ERROR |

### Events (TX → phone)

| Op | Name | Payload |
|---|---|---|
| `0x81` | HELLO | `version:u8` (6), `chunk:u16` (data bytes per DATA message at the current MTU), `boot:u32` (the logger's boot number), `clock_set:u8` (1 if it has had GPS time since boot) |
| `0x89` | ANGLER | v4 form: `index:u8`, `count:u8`, `buttons:u8`, `colour:u8`, `catches:u16`, `name`. Only to a client that sent HELLO without a phone id |
| `0x8A` | STREAM | `stream:u8`, `first_day:u32`, `last_day:u32`, `segments:u16`, `total:u32`, `unsynced:u32`. 20 bytes |
| `0x8B` | STATUS_END | none |
| `0x8C` | SEGMENT | `stream:u8`, `day:u32`, `offset:u32`, `length:u32` |
| `0x90` | DATA | `offset:u32` (position in the segment), then bytes |
| `0x8D` | SEGMENT_END | `stream:u8`, `day:u32`, `end:u32`, `crc:u32` |
| `0x8E` | SYNC_DONE | `unread:u8`: files or folders with data for this phone that the logger couldn't read off its card. 0 means this phone has everything. Firmware before 2026-12-27 sends no byte |
| `0x8F` | ACKED | `stream:u8`, `day:u32`, `end:u32` |
| `0x91` | FETCHED | `segments:u16` |
| `0x92` | INFO | `card_mb:u32`, `free_mb:u32`, `boot:u32`, `buttons:u8`, then the firmware version (git commit, ASCII) |
| `0x94` | FW_INFO | `build:u32`, `max_size:u32` (bytes the update slot holds), `slot:u8` (0 or 1), `result:u8` (last update: 0 none, 1 updated, 2 rolled back, 3 on trial now), `key:u8` (1 if updates are set up), then the firmware version (git commit, ASCII) |
| `0x95` | OTA_READY | `chunk:u16` (data bytes per OTA_DATA), `window:u16` (bytes the phone may send ahead of the last OTA_ACK) |
| `0x96` | OTA_ACK | `received:u32` |
| `0x97` | OTA_DONE | none: the update checked out and is installed; the logger restarts about 1.5 s later |
| `0x98` | HOME | `set:u8`, `lat_e7:i32`, `lon_e7:i32`, `radius_m:u16`, `away:u8` (1 while a trip is under way). 13 bytes |
| `0x99` | DEMO | `on:u8` (1 while demo mode is on) |
| `0x9A` | FRESH | the archive folder's path on the card (ASCII), e.g. `/archive/20261210-004512` |
| `0x9B` | GPS | `flags:u8`, then a state each for at sea, SouthPAN and power save (`u8`: 0 GPS off, 1 checking, 2 the chip reports it as set, 3 refused, 4 no answer), `quality:u8` (the fix now: 0 none, 1 GPS, 2 with corrections), `sats:u8`, then the chip's hardware version (ASCII, empty until known). At most 17 bytes |
| `0x9C` | ARCHIVE | `first_day:u32`, `last_day:u32` (of its track, 0 if none), `total:u32` (bytes), then the folder's name |
| `0x9D` | ARCHIVES_END | none |
| `0x9E` | ARCHIVE_OPEN | none |
| `0x9F` | SCREEN | `bright:u8`, `dim:u8` (percent) |
| `0x93` | PERSON | `index:u8`, `count:u8`, `buttons:u8`, `colour:u8`, `catches:u16`, `person_id:u16`, `name`. At most 21 bytes |
| `0xEE` | ERROR | `code:u8`, then a short ASCII message |

### Error codes

| Code | Meaning |
|---|---|
| 1 | Unknown command, including every v1–v4 command not listed above |
| 4 | Busy: a piece is being sent. Only ABORT, INFO and GET_ANGLERS are accepted |
| 5 | SD card not available, or the upload log or anglers couldn't be saved |
| 6 | Read error while sending |
| 7 | ACK's CRC doesn't match what was sent. Nothing is recorded; send SYNC again |
| 9 | Message too short |
| 11 | SET_ANGLER or SET_PERSON with a bad name or colour, a count outside 1–4, an index out of order, two anglers with the same name, or two with the same person id. Nothing changed; start again at index 0 |
| 12 | SYNC, ACK or FETCH before a HELLO with a phone id |
| 13 | ACK for something other than the piece just sent |
| 14 | SET_HOME outside the world, or a radius outside 20–5000 m. Nothing changed |
| 15 | START_FRESH without the word `FRESH`. Nothing changed |
| 16 | SET_GPS with SouthPAN and power save together, or an unknown flag. Nothing changed |
| 17 | No archive with that name |
| 18 | SCREEN with a bright level outside 30–100 or a dim level over 30. Nothing changed |
| 20 | OTA_BEGIN: on battery below 3.7 V |
| 21 | OTA_BEGIN: bigger than the update slot |
| 22 | OTA_BEGIN: build not newer than the running one, and flag bit 0 not set |
| 23 | OTA_DATA out of order, or past the announced size. The update is cancelled |
| 24 | Writing the flash failed. The update is cancelled |
| 25 | OTA_END: the signature doesn't match the image and build. Nothing is installed |
| 26 | OTA_END: not a valid firmware image. Nothing is installed |
| 27 | OTA_BEGIN: this firmware has no signing key, so updates are off |
| 28 | OTA_DATA or OTA_END without OTA_BEGIN |
| 29 | OTA_END before all the bytes arrived |

## Phone id and the upload log

The app makes a random 16-byte **phone id** when it's installed and sends it in every HELLO. The logger keeps one upload log per phone id on the card (`/data/sync/<id in hex>.log`): for each segment, how many bytes that phone has acknowledged. A sync sends each segment from that point on.

- A **reinstalled app** makes a new id, so it starts with an empty log and gets the whole history from the logger.
- **Two phones** each have their own log and each get everything.
- HELLO without a phone id (or with 16 zero bytes) still works for GET_ANGLERS, SET_ANGLER and INFO, but not for SYNC, ACK or FETCH.

The upload log is append-only text, `<stream> <day> <offset>` per line, last line wins, compacted when it gets long.

## A sync

```mermaid
sequenceDiagram
    participant P as App
    participant L as Logger
    P->>L: (connect, enable notifications on TX)
    P->>L: HELLO <phone id>
    L-->>P: HELLO v6, chunk 239, boot 42, clock set
    P->>L: STATUS
    L-->>P: STREAM track ... unsynced 51234
    L-->>P: STREAM events ... unsynced 812
    L-->>P: STREAM power ... unsynced 6100
    L-->>P: STATUS_END
    P->>L: SYNC
    L-->>P: SEGMENT track 20261130 @0 len 51234
    L-->>P: DATA @0 (239 bytes)
    L-->>P: DATA @239 ...
    L-->>P: SEGMENT_END track 20261130 end 51234 crc 0x1c291ca3
    Note over P: check CRC, import the rows, save
    P->>L: ACK track 20261130 51234 0x1c291ca3
    Note over L: record in the upload log
    L-->>P: ACKED track 20261130 51234
    P->>L: SYNC
    L-->>P: SEGMENT events 20261130 ...
    Note over P,L: ... until
    L-->>P: SYNC_DONE
```

- SYNC sends **one piece** of at most 64 KB: from where the phone's upload log says it's up to, to the end of the segment (or 64 KB on). A longer segment takes several SYNCs. Pieces come undated first, then day by day, track before events before power.
- DATA messages arrive in order, with no gaps. Each `offset` is the position in the segment; the first equals SEGMENT's `offset`.
- The CRC is standard CRC-32 (zlib, PNG): reflected, polynomial `0xEDB88320`, initial value and final XOR `0xFFFFFFFF`, over the piece's bytes only. The CRC of `The quick brown fox jumps over the lazy dog` is `0x414fa339`.
- The phone sends ACK only after it has checked the CRC and **saved** the rows. The logger records the ACK only if it names the piece just sent and the CRC matches. Then the next SYNC moves on.
- **Resumable.** If the link drops or the phone sends ABORT mid-piece, nothing is recorded: the next SYNC sends that piece again. At most one piece is lost.
- A piece starting at offset 0 includes the file's header row. A piece is cut at 64 KB wherever that falls, so it can end, and the next one start, in the middle of a row. The phone keeps each day's bytes in order and reads rows only up to the last newline, then checks each row's `check` column ([data-format.md](data-format.md#the-check-column)).
- SYNC_DONE with `unread` 0 means the phone has every byte that was on the card when the sync started. A file the logger can't open is skipped and counted in `unread`, and nothing is recorded for it, so the next sync tries it again. Rows logged since come next time.

## STATUS

One STREAM per stream, for the app to show "new data from 3 days" without downloading anything:

| Field | Meaning |
|---|---|
| `first_day`, `last_day` | The first and last dated day with data, 0 if none |
| `segments` | Day files, including undated |
| `total` | Bytes on the card for this stream |
| `unsynced` | Bytes this phone hasn't acknowledged. 0 without a phone id |

## FETCH

`FETCH streams from_day to_day` forgets this phone's acknowledgements for the matching segments (`streams` bit 0 track, 1 events, 2 power; days inclusive; undated segments when `from_day` is 0), so the next SYNC sends them again from the start. It's a repair tool, for an app that lost data. FETCHED says how many segments were reset.

## Anglers

The logger knows 1 to 4 anglers, in button order: who is on each button. Each has a **person id** (permanent, never reused), a name and a colour. They're kept on the card in `/anglers.txt`; without it they're Jase (1, blue) and Matt (2, orange). Catch rows record the button, person id and name at the time ([data-format.md](data-format.md#anglers)).

**Names** are 1–12 ASCII characters: letters, digits, spaces, `-`, `.` and `'`, with no space at either end. Two anglers can't have the same name (ignoring case).

**Colours:**

| Value | Colour | RGB |
|---|---|---|
| 0 | blue | `#2196F3` |
| 1 | orange | `#FF5722` |
| 2 | green | `#4CAF50` |
| 3 | purple | `#9C27B0` |
| 4 | teal | `#009688` |
| 5 | pink | `#E91E63` |

**SET_PERSON**: send one per angler, index 0 to count − 1, in order. Index 0 starts a new set. The app owns the people, so it sends each one's person id. A person id of 0 means "keep the id of the current angler with this name, or assign a new one". The logger checks each message as it arrives and replies ERROR 11 straight away if one is bad; the set is then dropped. When the last one arrives, the logger saves the set, logs an `anglers` event, and replies with a PERSON for each angler. If the card can't be written, ERROR 5 and the old anglers stay.

**SET_ANGLER** is the v4 form without ids: the same as SET_PERSON with every person id 0.

**PERSON**'s `catches` is that button's catches this trip (since it began), less the ones undone. `buttons` is how many catch buttons are fitted (2 on this board); an angler with `index >= buttons` is shown but can't log a catch yet.

Example: Jase (id 1, blue) and Sam (id 7, green):

```
15 00 02 00 01 00 4a 61 73 65     SET_PERSON index 0, count 2, blue, id 1, "Jase"
15 01 02 02 07 00 53 61 6d        SET_PERSON index 1, count 2, green, id 7, "Sam"
```

The logger replies `93 00 02 02 00 03 00 01 00 4a 61 73 65` (Jase, 3 catches this trip) and `93 01 02 02 02 00 00 07 00 53 61 6d`.

## Firmware updates

The app can install new logger firmware over this link. The logger records until it restarts into it. The image is the `firmware.bin` that GitHub Actions builds and bundles in the app ([releases.md](releases.md)), with `firmware.json` giving its build number and `firmware.sig` its signature.

1. **FW_INFO** tells the app the running build, so it offers the update only when the bundled build is higher.
2. **OTA_BEGIN** `size`, `build`, `flags`. The logger refuses if it's on battery below 3.7 V, if the image won't fit, if the build isn't newer (unless flag bit 0 asks for an older one, which is how the app rolls back to a previous release), or if it has no signing key. Otherwise it gets the other app slot ready and answers OTA_READY.
3. **OTA_DATA** `offset`, bytes, in order from 0, `chunk` bytes at a time (the last one shorter). Use Write Without Response. Stay at most `window` bytes ahead of the last OTA_ACK. The logger sends OTA_ACK every 2048 bytes and once all `size` bytes are in.
4. **OTA_END** with the signature. The logger checks it, checks the image's own header and checksum, makes the new slot the boot slot, answers OTA_DONE and restarts into it.

The **signature** is ECDSA P-256 over SHA-256 of a 36-byte manifest: SHA-256 of the image, then the build number (u32 little-endian). The logger checks it with the public key built into its firmware (`keys/firmware-signing.pub.pem`). So only images from the GitHub build install, and a genuine image can't be passed off as a newer build.

Anything else during an update gets ERROR 4 (busy), except ABORT, FW_INFO and a fresh OTA_BEGIN (which starts again). ABORT, a disconnect or any error cancels the update. The running firmware is never touched, so the app just starts again from OTA_BEGIN. At about 30 to 60 KB/s, a 1.3 MB image takes under a minute (an estimate).

**After the restart** the new firmware is on trial. Within 60 s of starting it must see the SD card mounted and data from the GPS, or within 3 starts. Otherwise the logger switches back to the old firmware by itself and writes a `fw_rollback` event; FW_INFO then reports `result` 2. A pass writes `fw_ok`. Holding both catch buttons while turning the logger on, for 3 s, boots the other firmware slot by hand.

## Flow control

The logger sends DATA notifications as fast as NimBLE has buffers, up to 16 each time through the main loop. When NimBLE runs out, `notify()` returns false and the logger tries the same chunk again on the next pass. A notification NimBLE has accepted reaches the phone in order unless the link drops, in which case the piece is sent again at the next SYNC. Nothing is acknowledged per chunk; the CRC at the end covers the piece.

Expect roughly 5 to 20 KB/s, depending on the phone's connection interval. A 6-hour day on the water is about 1.6 MB of track (every fix, once a second), so 1.5 to 5 minutes.

## Home

The home geofence decides the logger's trips ([metrics.md](metrics.md#trips)). The app owns it and sends it with SET_HOME during a sync when it changes; the logger keeps it in NVS, logs a `home` event, and replies with HOME. Latitude and longitude are degrees × 10⁷ (signed, little-endian). A radius of 0 clears the home, and trips go back to being by day. Firmware from before this replies ERROR 1, and the app keeps the change queued for the next sync.

## Demo mode

Demo mode shows a made-up trip on the logger's screen instead of the real one, for showing it off ([app.md](app.md)). The app owns the setting and sends it with SET_DEMO during a sync when it changes; the logger keeps it in NVS and replies with DEMO. While it's on, catch presses play on the made-up trip and nothing is written to the card, so the setting changes nothing that syncs. Firmware from before this replies ERROR 1, and the app keeps the change queued for the next sync.

## Screen levels

How bright the logger's screen is: `bright` for 30 s after a press (30–100 %, 90 unless changed), and `dim` the rest of the time (0–30 %, 10 unless changed; 0 turns the screen off). The app's Dev screen sets them, and the logger keeps them in NVS and shows a change at once: a new dim level for 4 s, then the bright one. Every sync reads them, so the sliders follow a change made elsewhere. Firmware from before this replies ERROR 1, and the app keeps the change queued.

## GPS features

Switches for three of the GPS module's own features ([gps-module.md](gps-module.md)). The app's Dev screen sends them with SET_GPS during a sync when they change, and the logger keeps them in NVS. The logger answers at once, usually with "checking": the GPS chip takes a few seconds, so the app asks GET_GPS every half second, for up to 10 s, until nothing is checking. Every sync asks GET_GPS once, so the switches follow a change made elsewhere. Firmware from before this replies ERROR 1, and the app keeps the change queued.

## Start fresh

The one exception to the logger never moving its data, for clearing out development or test data (the app's Settings, "Start fresh"). `START_FRESH` moves `/data` (every stream and every phone's upload log) and `/legacy` into a new folder `/archive/<UTC YYYYMMDD-HHMMSS>` (`/archive/boot<n>` before the clock is set), so it doesn't sync or show again. Nothing is deleted.

`from` (UTC seconds) is when the person chose Start fresh on the phone. What the streams logged from then on goes back into `/data`: later days are moved back, and that day's later rows are copied, as are undated rows from boots that got the time after that moment. The trip starts again from zero unless it began after `from`. Without `from`, and on firmware from before 2026-12-28, which ignores it, everything goes to the archive. The anglers, home and demo setting stay. Every phone's upload log starts again empty, so the kept rows are sent again; the app stores each row once.

The app:

1. erases the phone and notes the time, but keeps its phone id, so the logger sends only what this phone hasn't had;
2. at each sync until the logger has archived, leaves out points, catches and battery readings from before that time;
3. sends `START_FRESH` only after `SYNC_DONE` with no unreadable files (and on version 5, which archives everything, nothing left at all), so a trip made after choosing it is on the phone before anything is archived, whatever the firmware. While the logger is away from home on a trip (HOME's `away`) it waits for a later sync.

If the logger replies with an ERROR (1 on firmware from before this, 5 if the card couldn't be written), the sync still finishes and the request stays for the next one.

## Archives

The app's Settings, "Bring back trips". `ARCHIVES` lists the folders under `/archive`, whichever firmware made them. `OPEN_ARCHIVE` makes `STATUS`, `SYNC` and `ACK` read one of them instead of `/data` until the next `HELLO`: only the streams in `streams` (bit 0 track, 1 events, 2 power), and only undated rows and days `from_day` to `to_day`. Nothing in the archive is written or moved, so there's nothing to put back; acknowledgements last until the link drops, and an interrupted run starts again. The app asks for one day of the phone's time, and keeps the points and catches inside it.

## Version history

| Version | Change |
|---|---|
| 1 | File transfer: HELLO, LIST, GET, CONFIRM, ABORT. Confirmed files moved to `/uploaded` |
| 2 | Trip meter: METER, METER_RESET, the METER event |
| 3 | ERASE_LOGS and the ERASED event |
| 4 | Anglers: GET_ANGLERS, SET_ANGLER, the ANGLER event; `undo` rows |
| 5 | The data streams. HELLO carries a phone id and replies with the boot number and clock state. New: STATUS, SYNC, ACK, FETCH, INFO, SET_PERSON and their events; PERSON replaces ANGLER for a client with a phone id. Removed: LIST, GET, CONFIRM, METER, METER_RESET and ERASE_LOGS (now ERROR 1). A v4 client can't sync with a v5 logger |
| 6 | The same messages, from a logger that can always be found and goes on recording while a phone is connected. A v5 client works with it |
