# The Big League: the Android app

The Big League is the phone companion for the logger. It syncs the logger's data over Bluetooth LE, works out trips and catches from it, and shows each trip on a map with a replay, the catches per angler, matching gallery photos and the conditions at each catch. It's phase 1 of [premium-proposal.md](premium-proposal.md).

The app was called Catch Log until 2026-12-29. The old name stays where phones and links depend on it: the Android id `au.shelley.catch_log`, the database `catch_log.db`, the signing secrets, and the `catch-log-*.apk` file, which installed apps look for when they update.

- Flutter, Android only for now. Nothing in the code rules out iOS later.
- Local-first: SQLite on the phone, no account, no cloud.
- One API key, for the satellite pictures ("Map and replay"). Weather comes from Open-Meteo, free and keyless.

The code is in [`app/`](../app).

## Using it

1. Switch the logger on. (With firmware from before protocol version 6, also hold its **BOOT** button for 2 seconds, until its screen says "Transfer". The app says so.)
2. Open The Big League near it. It looks for the logger quietly whenever it's on screen, connects and syncs by itself, and shows how it's going at the top of the home screen. The first time, tap **Sync**, so Android can ask for **Nearby devices**. That permission is Bluetooth only: the scan is declared `neverForLocation`.
3. The sync brings across everything this phone doesn't have yet: GPS track, catches and other events, and battery readings ([data-format.md](data-format.md)). It comes in pieces of up to 64 KB. Each piece is checked (CRC-32), saved, and only then acknowledged, so the logger's upload log for this phone never runs ahead of what the phone has. A piece that fails or is interrupted comes again next time. Nothing on the logger is deleted, and the app never mentions files.
4. The logger goes on recording all through, and the home screen says so. (Older firmware stops until BOOT is held again, and the home screen says that.)
5. Trips appear on the home screen. Tap one for the map, replay, catches and conditions.
6. The **trip meter** at the top of the home screen counts catches, distance and time on the water since you last tapped **Reset**. It's the phone's own: the logger's screen has a separate trip, from power-on. The **All time** card below it never resets.

**Anglers on the buttons** (Settings) says who is on each catch button, with a name. Whoever is on button 1 is purple and on button 2 light blue, everywhere in the app and on the logger; anyone after them picks one of the logger's six colours. The logger stores the list and writes each catch with the button, the person's permanent id and their name, so a button can change hands over the years without mixing anyone's catches up. Pick someone the logger already knows from the person button beside the name, so they keep their id. A change is saved on the phone and sent at the next sync (protocol `SET_PERSON`); until then the screen says it's waiting. If the logger refuses it (a bad name, two the same), the sync carries on and the change stays queued. Renaming someone renames all their catches. The logger has 2 buttons, so a third or fourth angler shows on its screen but can't log a catch yet.

**Settings** (the gear at the top of the home screen) holds everything else, in three groups. **Logger:** anglers on the buttons, home, logger firmware. **Data:** Demo, Old trips and Start fresh. **App:** updates, about and Dev.

**Demo** (Settings, Data) is one switch for the Bemm River sample session, in the app and on the logger together ([game.md](game.md#demo-mode)). On, the app loads the session (dated 52 weeks back so it can't clash with real logs) and the logger's screen plays it at the next sync (protocol `SET_DEMO`); while it's on, catch presses on the logger play on the made-up session and nothing is recorded, so switch it off before fishing for real. Off removes the session from the app and puts the logger back on the real one at the next sync. The app offers to sync straight away. The button on the empty home screen switches it on too.

**Old trips** (Settings, Data) brings in trips from before this logger, from GPX files or from Google My Maps.

**GPX files** are the better source, because every point has its own time and often its speed. Pick all of a trip's files together (the old logger wrote one an hour): the app joins them, skips empty ones, and splits them into trips at breaks of more than 45 minutes. A pin without a time takes the time of the nearest point, which for the old logger's pins is the very point it was dropped on. The old logger's files (named "JPI4 Track" inside) hold local time marked as UTC, with the date a day late until midnight UTC, and the app corrects both. Pins at 0, 0 were dropped before the GPS had a fix: they can't be placed, so they're left out and the preview says how many.

**My Maps:** paste a map's link; the app downloads its KML, shows the date, times and catch pins it found, and adds it as a trip. The map has to be shared by link, because the app never signs in to Google. My Maps doesn't keep the time of each point, only when a track started and how long it took, so the app spreads the points evenly over that and gives each pin the time of the nearest point on its track. Catch times and speeds are therefore estimates, and the trip says so. A layer named after one of the old logger's files (`track20230225074618.309.gpx`) gets the same clock correction as the file would.

Either way, any named pin other than a track's start or end counts as a catch by that name. **Change start** moves the whole trip when its date or time is wrong. Adding a trip that's already here (the same file or map, or one starting at exactly the same spot, such as the GPX files a map was made from) replaces it. Old trips count in **All time**, and in the trip meter until its first **Reset**. They can't be added on top of another trip, and can be removed one at a time.

**Start fresh** (Settings, Data) clears out old or test data from the phone and the logger together, after two confirmations: a list of what goes, then typing FRESH. The phone is cleared at once (every trip, catch, event, battery reading, the received data, cached weather and tides, the trip meter's reset) and Demo is switched off. The next sync brings what this phone hasn't had, keeps only what was logged after Start fresh was pressed, and then has the logger move what's older into an archive folder on its card and start its trip from zero ([ble-protocol.md](ble-protocol.md#start-fresh)). So nothing old can sync back, and a trip made in between isn't lost. **Bring back trips** (Settings, Data) lists those archives and brings one day back to this phone; the archive stays as it is. If the archive took a trip's `trip_start`, the app finds the trip from its points instead ([metrics.md](metrics.md)). Points logged at home belong to no trip: the sync screen says so when that's all that came, and Settings counts them. The anglers, home and other settings stay, and photos stay in the gallery. Bringing trips back, and keeping a new trip on the logger too, need the logger's firmware from 2026-12-28 or later.

**Dev** (Settings) has two sliders for the logger's screen, how bright it is after a press and how dim the rest of the time (0 is off, protocol `SCREEN`), and switches for three features of the GPS module: At sea mode, SouthPAN corrections and power save ([gps-module.md](gps-module.md)). A change goes to the logger at the next sync (protocol `SET_GPS`), which waits a few seconds for the GPS chip's answer and shows it under the switch. SouthPAN and power save switch each other off.

## Building and running

### One-time setup (this PC)

Everything lives on short paths under `C:\src\tools`, because Windows long paths are off on this PC:

| Tool | Where | Notes |
|---|---|---|
| Flutter 3.47.9 stable | `C:\src\tools\flutter` | |
| Temurin JDK 17 | `C:\src\tools\jdk17` | `winget install EclipseAdoptium.Temurin.17.JDK --location C:\src\tools\jdk17` |
| Android SDK | `C:\src\tools\android` | cmdline-tools, platform-tools, build-tools 36, platforms 36 and 37.0, NDK 28.2, CMake 3.22 |
| Pub cache | `C:\src\tools\pub` | `PUB_CACHE` |
| Gradle home | `C:\src\tools\gradle` | `GRADLE_USER_HOME` |

`C:\src\tools\env.ps1` sets those variables and the `PATH`. Dot-source it in each new PowerShell window:

```powershell
. C:\src\tools\env.ps1
```

Flutter itself was pointed at the SDK and JDK once with `flutter config --android-sdk C:\src\tools\android --jdk-dir C:\src\tools\jdk17`.

Use **PowerShell**, not Git Bash.

The new Android SDK command-line tools (cmdline-tools 23) name packages with `/`, not `;`. For example: `sdkmanager "platforms/android-37.0"`.

### Run on the phone

With the S21 plugged in and USB debugging allowed:

```powershell
. C:\src\tools\env.ps1
cd C:\src\mine\gps-logger\app
flutter run
```

To build a debug APK only, use `flutter build apk --debug`. The first build downloads Gradle and the Android libraries, which takes several minutes.

### Tests

```powershell
flutter test
flutter analyze
```

The tests use the sample CSVs in `app/test/fixtures`. To regenerate those, run `python tool/make_fixtures.py` from `app/`.

`test/protocol_test.dart` covers the v5 codec (the doc's example bytes) and the session against `test/support/fake_logger.dart`, a pretend logger that implements protocol v5 with an upload log per phone, and injects faults: dropped chunks, corrupted bytes, disconnects and refused ACKs.

`test/streams_test.dart` covers the check column, reading each stream's rows (including firmware a0e22d2's short event rows), working out catches (dating undated ones from the clock event, undos by key, by time and migrated ones), and whole syncs through `SyncController.runSession` against the fake logger: only new data the second time, pieces cut mid-row, a dropped link, a refused ACK, anglers sent and refused, renames, erasing the phone, and Start fresh (including firmware that can't).

`test/metrics_test.dart` reads the shared fixtures in `test-data/` and checks the app gives the same figures as `tools/metrics.py` and the logger: 0 m and 0 s for `stationary-desk.csv`, and 6667 m and 11 205 s for `moving-noisy.csv`. It also checks the trip meter with a reset part way through a trip. The figures match exactly. The logger reports whole metres, so distances are compared rounded to the metre.

`test/logger_link_test.dart` runs the link against a pretend radio in fake time (connecting by itself, staying, letting go, not going back, retries, Bluetooth off and on), and whole automatic syncs against the fake logger.

`test/layout_test.dart` renders the home screen, what it says about the logger, every sync screen state, the erase flow, the anglers screen, the trip stats, the catch cards and the replay banner at the S21's size (360 × 800 dp). It does this at font scales 1.0, 1.1 (the S21's setting), 1.3, 1.5 and 2.0, and fails on any overflow. The test font is wider than Roboto, so it's stricter than the phone. The trip screen as a whole isn't covered, because its map is a platform view.

### Build settings that differ from Flutter's template

- **AGP 9.5.1 and Gradle 9.8.2** instead of the template's AGP 9.1.0. API 37 ships as `platforms/android-37.0`, and AGP 9.1 can't find it.
- **`compileSdk = 37`**, because permission_handler needs it. `targetSdk` stays at Flutter's default.
- **Java 17 for all plugins.** maplibre_gl declares Java and Kotlin 21, but its code doesn't need more than 17, and this toolchain is JDK 17. The override is in `app/android/build.gradle.kts`. Remove it if the JDK moves to 21.

## Architecture

```
app/lib/
  core/            pure Dart, unit tested
    crc32.dart       CRC-32 (zlib), the same as the firmware and web page
    streams.dart     the data streams' rows, the check column, dating undated rows
    catch_events.dart  catches from the events stream, less undos
    log_csv.dart     the old single-file CSV (sample and old trips) -> TrackPoint / CatchEvent
    my_maps.dart     old trips from GPX files or a Google My Maps link
    trips.dart       trip splitting, route segments, stats, replay interpolation
    gpx.dart         GPX 1.1 export (matches the web page's output)
    photo_match.dart photos -> nearest catch by timestamp
    astro.dart       sunrise/sunset, sun altitude, moon phase (SunCalc formulas)
    conditions.dart  Open-Meteo URLs, parsing, per-catch conditions
    review_server.dart  serves the TV review to the app and the Wi-Fi
  ble/
    protocol.dart    UUIDs, opcodes, command encoding, event decoding
    logger_link.dart the one shared link: looks, connects, stays, lets go
    ble_link.dart    scan and GATT transport (universal_ble)
  sync/
    logger_session.dart  the protocol state machine over any transport
    sync_controller.dart the sync flow and its UI states
    permissions.dart     Android 12+ Bluetooth permissions
  data/
    database.dart    SQLite schema
    repository.dart  import, trips, queries, caches
    tv_review.dart   what the TV review shows
  ui/              screens and widgets (Material 3)
```

### Sync

`LoggerSession` speaks [the protocol](ble-protocol.md) over a `LoggerTransport`. The real transport is Bluetooth LE through [universal_ble](https://pub.dev/packages/universal_ble), which is BSD licensed. The tests use `test/support/fake_logger.dart`, a pretend logger that also injects faults: dropped chunks, corrupted bytes, disconnects and stalls.

Connecting asks for MTU 247 and high connection priority, which gives 239-byte chunks. After HELLO (with this phone's 16-byte id, made once and kept in `settings`), the sync sends any change to the anglers or reads the logger's, asks for STATUS (how many bytes this phone is missing), then repeats SYNC, receive, check, save, ACK until SYNC_DONE. A piece is saved by `Repository.importPiece`: its bytes go into the day's copy under `logs/streams/<stream>/`, at their offset, and the rows are read from where reading last stopped up to the last newline, so a piece that ends mid-row is finished by the next one. A 15 s stall watchdog sends ABORT. A logger older than protocol v5 is told to update its firmware.

After the pieces, `Repository.afterImport` works out the people from `anglers` events, the catches from the events (`catch_events.dart`) and the trips. Catches keep their database ids from one sync to the next (photos hang off them), keyed by `event_key`: `boot:uptime_ms`, or the row for a migrated catch. A catch already stored by an older sync with the same time and angler is adopted rather than added twice.

#### The link

`LoggerLink` (`lib/ble/logger_link.dart`) is the app's one connection to the logger, shared by syncing and firmware updates.

- While the app is on screen it scans, closely for 30 s and then in Android's balanced mode. When it sees a logger it connects, and `SyncController` syncs without asking for anything.
- It stays connected. Anglers, home, Demo, GPS settings and Start fresh go to the logger as soon as they're changed. One the logger refuses waits for the next sync instead of being tried over and over.
- One thing uses the link at a time; the next waits its turn.
- It lets go after 2 minutes with nothing to do, or as soon as the app leaves the screen (a sync under way finishes first): a connection costs the logger battery, and only one phone can have it. It syncs again every 10 minutes while the app is open, each time the app comes back on screen, and when the logger comes back into reach. Something the person starts connects at once.
- Firmware from before protocol version 6 records nothing while a phone holds it in Transfer mode, and for 10 minutes after. So with that the link doesn't connect by itself again until the logger has stopped advertising for 20 s, or 10 min 15 s have passed. `LoggerLink.records` says which kind the phone last met.
- After a firmware update it leaves the logger alone for 70 s to test itself, then looks in, and the home screen says whether the update stayed.
- A failed connection or sync is tried again after 3 s and then 15 s, and then it rests the same way.

`SyncController` runs the whole flow as a set of states, and each state has its own screen:

| State | When |
|---|---|
| needs permission, permission blocked | Nearby devices isn't allowed yet, or Android won't ask again |
| Bluetooth off | It carries on by itself once Bluetooth is on |
| scanning, not found | After tapping Sync: searches for 12 s, then shows tips if nothing turned up |
| connecting, checking | Connecting, then the anglers and STATUS |
| transferring | Progress over everything to come, the piece being received, the speed and the time left |
| done | What arrived, and "View trip" |
| failed | What went wrong; everything received before it is kept |

### Data

| Table | What |
|---|---|
| `files` | Files from protocol v4 and earlier, and the sample trips, keyed by (name, CRC). The raw CSV is kept in `logs/` |
| `segments` | Schema version 4. For each stream and day: the bytes this phone has and how far its rows have been read. The bytes themselves are in `logs/streams/` |
| `events` | Schema version 4. Every events row, unique on the row itself |
| `power` | Schema version 4. Every battery reading, keyed by (boot, uptime). For the battery features to come |
| `people` | Schema version 4. Everyone the logger or the phone has known, by permanent person id. Who is on the buttons is in `settings` |
| `points` | Track points, keyed by time in ms. Importing the same rows again does nothing |
| `catches` | Unique on (time, angler). Catches with no date have a null time and are shown apart from trips. Schema version 4 added `event_key`, `person_id` and `button` |
| `trips` | Derived after every import. A trip is a run of records with no gap longer than 45 min. Its id is its start time. Schema version 3 added `water_s` (time on the water); `moving_s` and, in databases upgraded from version 2, `logged_s` are no longer used |
| `trip_conditions` | The Open-Meteo responses for each trip, cached so a trip opens offline |
| `settings` | Key-value settings, added in schema version 2: the trip meter's reset time, the phone id, and the anglers on the buttons (the logger's, and a change waiting to go) |

How trip stats are worked out:

- **Distance** and **time on the water** follow the movement rule in [metrics.md](metrics.md), the same rule as the logger and `tools/metrics.py`. [move_meter.dart](../app/lib/core/move_meter.dart) is a straight port. In short:
  - Points with HDOP over 5 are ignored.
  - The position must leave a circle of max(25 m, 30 m × HDOP) around the last counted position and stay out for 30 s before the move counts.
  - A gap of more than 900 s starts a new stretch.
  - Time on the water runs from the first move to the last in each stretch.
  - So GPS jitter while the boat sits still adds nothing. A logger on a desk reads 0 m, where the old leg-by-leg sum read about 3.2 km.
- Distances use the logger's atan2 formula with a radius of 6 371 009 m, so both round the same way. Points are fed in time order, which is the file order for the logger's files.
- The trip screen shows **On the water** where it used to show Moving time.
- **Max speed** is the fastest speed reading while moving. The logger's speed reading jitters too, up to 5 km/h on a desk, so readings at the stops and from poor fixes don't count.
- Schema version 3 recomputes every stored trip once, at start-up (`Repository.upgradeTrips()`), so trips synced before the rule show corrected figures.

### Trip meter and totals

The top of the home screen works like a car's trip meter. It shows catches per angler, distance and time on the water since the last **Reset**. The card below it shows the all-time totals: catches per angler, distance, time on the water, trips, and fish in all.

- The reset time is stored in the `settings` table (added in schema version 2) as UTC milliseconds, rounded to the second. The meter is worked out from the synced data and lives on the phone only. Protocol v5 dropped the logger's copy of it.
- Trips that started after the reset count in full. A trip under way at the reset counts only from the reset on: its stats are recomputed from the points and catches after it.
- Distance and time on the water use the movement rule above, as the logger does. For a trip under way at the reset, the first point at or after the reset starts a new stretch, as [metrics.md](metrics.md) says.
- The totals include catches the logger made before it had the time. The meter leaves those out, because it can't tell whether they came before or after the reset.

### Batteries

Settings > Batteries shows each set of batteries the logger has run on, the current one first: when it went in, the time switched on with it, and the charge as it fell. It's all worked out on the phone from the synced power readings (`lib/core/battery_sets.dart`), so sets from before the screen existed show too.

- A new set starts by the same rules as the logger's gauge ([battery-poc.md](battery-poc.md#battery-gauge)). The logger can't tell recharged batteries from different ones, so either starts a new set.
- The charge comes from the voltage with the screen dim, on the logger's own curve, and only falls within a set. Hours are time switched on, on battery; time off and on USB isn't counted.
- "In by" instead of "Since" means the set may have gone in earlier: the logger had no GPS time then, or this phone's readings begin part way through its charge (after Start fresh, for example).
- Readings in Transfer mode or with the screen bright aren't used for the charge: the extra load pulls the voltage down. A dip that recovers later doesn't count as charge used either.
- Firmware updates (`fw_update` events) are marked on the chart. What was used from the last reading before one to the first after it is shown, and kept out of the drain rate and the time left.
- Sets run for under 15 minutes are left out, unless it's the latest.
- Time left and hours per full charge show after 2 hours and 5% of use.

### Map and replay

- **Base map:** satellite pictures, in light and dark mode alike, drawn by MapLibre ([maplibre_gl](https://pub.dev/packages/maplibre_gl)). They replaced the drawn map everywhere a track is shown. Jason, 2026-12-29: "Satellite is definitely required. Let's replace the cartoon background." and "Yes replace everywhere." The home area picker still uses OpenFreeMap's `liberty` style, where street names help.
- **Contrast:** the route has a dark outline (`#0f172a`, 85% opacity) under the speed colours, and each catch pin sits on a dark ring. The track still to come is white at 40%. The replay page and the TV review use the same look. A white outline was tried and washed the speed colours out. The trip screen uses light status bar icons over the map in both themes.
- **Where the pictures come from:** `map_style.dart` picks the source. With a `MAPTILER_KEY` at build time it's MapTiler's satellite tiles, about 1 to 2 m a pixel (free plan, non-commercial, 100,000 requests a month). The key is a GitHub Actions secret, never in the repo, though anyone could dig it out of the APK. Without one it's EOX's Sentinel-2 cloudless (CC BY-NC-SA 4.0): no key, but 10 m a pixel, with water near-black at fishing zooms. The credit stays on the map. Esri World Imagery was the other candidate, but its keys run out after a year.
- **Route:** dots coloured by speed for motoring, up to yellow when flat out, and a line for each drift in the colour of whoever caught more on it, grey for no fish and orange for a tie (`driftColors` in `replay_track.dart`). In a replay a drift has the colour of whoever is ahead on it so far. A stretch on foot is a line too, in cream (`walkLines`, `kWalk`). Each feature carries its end time.
- **Points as logged:** the map, the replay, the trip list thumbnails and the GPX export all use every point as the logger wrote it, noise and all (decided 2026-12-09). Nothing is pinned, smoothed or left out, so a stop under cover shows as the scribble the GPS really gave. Max speed is the highest logged reading up to 120 km/h.
- **Hotspots:** under the track, fish that overlap add up from green to red ([tv-review.md](tv-review.md), "Hotspots"). A playing replay draws them itself (`paintHotspots`). Paused, and with the whole trip showing, they're a MapLibre heatmap layer set to the same sizes and scale.
- **All-time heat map** (in the trip's menu): the hotspots add up every trip's catches, old trips brought in too, instead of this trip's alone. Jason, 2026-12-30: "I'd also like to be able to see an all time heat map overlay." The demo's catches are left out. It works in a replay as well: the other trips' fish are there from the start and this one's add to them as they're caught. Same drawing, size and see-through as the replay's, but red starts at 10 fish in one place (`kHotTopAllTime`), because the best spot in the five Bemm sessions already adds up to 7.6. Once a spot passes 10, red moves up in fives (`allTimeTop`), so that only the best spots are full red. It's off each time a trip is opened. The TV review, the replay page and the video don't have it.
- **Catch pins:** circles in each angler's player colour: purple for button 1, light blue for button 2. Tapping a pin scrolls the sheet to that catch.
- **Car, on foot or boat:** every replay's marker shows which it was (`core/ways.dart`, drawn by `ui/vehicles.dart`). Jason, 2026-12-29: "The transitions are the key. We may need to wait to be sure, but then backtrack for a better starting point."
  - Nobody changes vehicle on the move, so the track is cut wherever it stood still for 20 s. Each leg between gets one answer from the whole of it. Over 9 km/h is the boat if it's mostly on the water, otherwise the car. A slow leg on land that covers 20 m or more is on foot, however brief. Standing still goes with what's around it: the car where it's parked, the boat at the jetty. A change goes back to where that leg began. The car and the boat last at least a minute, so the marker doesn't flicker.
  - Jason, 2026-12-30: "There's almost always a small walk from the car to the boat. Walking speed on land is walking." Of the ten launches and landings in the five Bemm sessions, one landing isn't in its log. The other nine all have that walk, 60 m or so in about a minute, and all nine show it.
  - A parked car's GPS wanders at walking speed, and a car creeps in a queue. So with no boat at either end, a walk has to get 45 m clear of the car for 20 s, or have a fish in it. And if the car next drives off from over 40 m away, it was the car all along. A car that creeps the last few metres to where they get out and walk, after standing still for 20 s, can still pass for part of the walk.
  - It's only the boat if it got under way at some point: 100 m in 40 seconds on the water, or 200 m well out from the shore. Anything else is somebody fishing off the rocks or a bank. Tested with a real still logger's wander laid along shorelines, up to 45 m out on the map (2026-12-30): the rule before this one, 25 m from the shore, turned most of those into a boat. A slow boat (under 9 km/h all day) up a river under 50 m wide can pass for walking.
  - Where the water is comes from the built-in map at Sydenham Inlet, and from OpenFreeMap's vector tiles anywhere else (`core/shore.dart`), kept on the phone after the first time. With no signal that first time, it's the boat throughout. A river the map draws only as a line isn't water to it.
  - One leap in the track isn't speed. Where the GPS dropped out, a trip from My Maps has the whole way done in a few seconds (628 km/h on 25 Feb 2023), and that made the boat a car for its first half hour. Only over 75 km/h kept up for 20 s and 3 points is surely the car.
  - Stood still takes in the last few steps before it and the first few after, so a change next to a walk moves up to 15 m to where the walking really starts or stops. At Bemm that was 6 to 12 s. Jason, 2026-12-30: "you can see that in various parts when it transitions into the car. The separation is not quite right."
  - A slow stretch on land is never a drift.
  - Somewhere new, the first look can come back after the map is up. The track is then worked out again (`didUpdateWidget` in `trip_map.dart`), so the walk doesn't stay dots until the trip is next opened.
  - The replay slows for a short walk, so it gets at least 6 s on screen whatever the speed (`replaySpeed`). A longer one keeps the replay's speed.
- **Where they stopped, nothing wanders** (`core/stops.dart`). Jason, 2026-12-31: "I'm very interested in reducing the noise when the device is stopped", worst "every time after the car or boat stops". A still GPS wanders a few metres over minutes, and tens of metres under a roof. So each stop is drawn as one place, the middle of it. The map, the app's replay, the TV review and replay links get that track. The log, GPX, distance, drifts and car, walk or boat still come from the points as logged.
  - The car has stopped after 45 s within 8 m, the boat after 3 minutes. It lasts until they're 45 m away in the car or 15 m in the boat, and the way off starts from where they were last within 8 m. A stop never crosses a change between car, walk and boat, so the short walk to the boat stays. Drifts aren't touched.
  - On foot there are no stops, only light smoothing. Drawn as one place, a stop on foot hid where they were. Jason, 2026-12-31: "With noise, I could see which side of the rocks I was on. Would a 1d Kalman filter be better? Still noisy but in between." So it's a Kalman filter for north and one for east, run forwards and then back so the line doesn't lag. On his hour on the beach at Yarra Bay (31 December 2026, a point a second), 40 minutes around one spot go from 2.2 km of line to about 240 m, and points on the walks move 1.6 m as a rule, 6 m at most. It can't tell slow GPS wander of a few metres from real steps, so that stays. Walks are drawn, and sent to the TV and in links, with a point every 2 m.
  - On the five Bemm sessions, before walks were left out, that's 29 stops, 3 h 43 min in all, with 5 km of wander. Every drift on the links came out the same as before. Not tested on a trip from the current logger, with a point a second.
  - Where it isn't known whether they were in the car or the boat (no signal the first time), the boat's rule is used.
- **Replay, paused or moved by hand:** layers on the map, so it can be looked around in. A filter (`t <= now`) reveals the route and pins over a faded copy of the whole route, and one point moves for the boat. `setLayerProperties` resets every property it isn't given, so always pass a layer's full set: leaving some out made the small dots large and grey in b240 to b256.
- **Replay, playing:** the live map isn't touched. Zooming it lagged on Jason's phone even with nothing else changing (2026-12-28), because it draws every road and name again for each step. So there are two maps. One shows the current view, with the track, catches and boat drawn over it by Flutter (`replay_track.dart`). The other goes to the next view out of sight and loads it. There's no zooming: a cut swaps the two finished pictures in one frame (`trip_map.dart`), the boat keeps going, and a ring closes in on it and goes. A small map at the top left shows which part of the trip it is (`mini_map.dart`). The second map goes through all the views once, under the first, as soon as it's up, so their tiles are on the phone before Play. If a view still isn't ready when its time comes, the boat waits for it, 2.5 s at most. If the second map hasn't loaded (no signal), the map's own layers and camera are used. What each view shows and where it cuts goes by the TV review's rules and numbers ([tv-review.md](tv-review.md), "The boat drive"). The camera and views are in `lib/core/replay_camera.dart`, and `test/replay_map_test.dart` plays a trip on stand-in maps. Set `REPLAY_SHOTS` to a folder to save its frames.
- **Photos in the replay** load and decode two ahead (`photos_ahead.dart`). Until b262 one was only fetched after the boat had stopped for it, so the replay stood still over a bare map. The boat waits for one that isn't ready, 2.5 s at most, then goes on without it.
- **Travel and photos take turns** (`core/replay_turns.dart`), with the TV review's pauses ([tv-review.md](tv-review.md), "Taking turns"). The trip screen asks it each frame whether the boat may move.
- **Only the clock and slider** are rebuilt while the boat moves, not the trip screen.

- **The trip's menu** (`ui/trip_menu.dart`): one floating button at the top right of the map holds TV review, Send replay, Make video, the all-time heat map, Fit route and Share GPX. Jason, 2026-12-30: "there are now too many actions from the replay and they need to go into a floating menu button." Anything new to do with a trip goes in there, not in another button. It's at the top because the views leave room there, and a button lower down would cover the track. It stays over the sheet when that's pulled right up. Fit route is grey while the replay plays, which has the camera.
- **Send replay:** shares a link that plays the session in any browser, for anglers without the app. See [replay.md](replay.md).
- **TV review:** the score review for the big screen. See [tv-review.md](tv-review.md).

### Photos

Photos need `READ_MEDIA_IMAGES`, or the user-selected subset on Android 14+. The trip screen explains why before it asks. With only some photos allowed it points to Settings for the rest, because Android's picker for that shows every photo and can't be narrowed to a date. Photos stay on the phone, and only their times, file names and places are read. `ACCESS_MEDIA_LOCATION` is for the places; Android gives it without asking once all photos are allowed.

Photos are looked up by when they were taken (`session_photos.dart`), not when the file reached the phone, which is what `photo_manager`'s own date filter goes by. That one misses photos carried over from an older phone. Android also leaves the date taken empty when a photo has no time zone, so a camera's dated file name counts too, read as the time where the session was.

The app picks photos taken from 5 min before the trip to 30 min after it. It also takes ones from another time on the same date if they were taken within 300 m of the track (`photoMoment`). Each photo goes to the catch made up to 20 min before it, or up to 3 min after it to allow for clock skew. Time before a catch counts double, so a photo goes to the catch it follows. Photos that don't match a catch are counted as "other photos from this trip".

### Judging the biggest fish

Jason, 2026-12-31: size matters to who's winning, but "we actually generally make it up. From memory." Nothing gets measured on the boat, so they judge it from the photos, "on the couch at home. And not out on the boat."

**Biggest fish** in a session's menu (`ui/fish_judging_screen.dart`, rules in `core/fish_judging.dart`):

1. The photos near each catch of that day come up together (`PhotoService`, on the phone only). They tap the big fish, biggest first, and stop when the rest aren't big. A photo with no fish in it just isn't tapped, so the app doesn't have to know what's a fish. A tap on the name says who really caught it (it changes this judging, not the catch count), and a big fish with no photo can be added.
2. The day's biggest meets the biggest of the trip's other days, two at a time, until one is left. "Can't split them" shares it.
3. Then it says who's winning. The **trip champion is the best of three** (Jason's pick, 2026-12-31): most fish, biggest fish and most big fish count one each, and a tie in one gives it to nobody. Fishing from home goes by the day, a trip away by the trip, grouped as in the TV review (`tripGroup`).

The app doesn't measure fish from photos: with nothing of known size in the picture it can't be trusted, and a fish held close to the camera looks bigger. The answers are kept as JSON in the `judged_fish` setting and stay through Start fresh, because nothing could bring them back.

The TV review still gives Trip Champion to the most fish (`medals` in `assets/review/index.html`).

### Conditions

- **Sun and moon** are calculated on the phone: sunrise and sunset, "40 min after sunrise", and the moon phase and illumination.
- **Weather** comes from Open-Meteo's forecast API for trips in the last 80 days, and from its archive API for older ones: wind and gusts in knots, direction, MSL pressure with its 3-hour trend, and air temperature.
- **Marine data** comes from Open-Meteo's marine API with `cell_selection=sea`: wave height, period and direction, and sea surface temperature.

The app makes one request of each kind per trip, at the middle of its catches rounded to 0.1 degrees (about 10 km, so the fishing spot itself is never sent), and caches the responses. Values are interpolated to each catch's minute. Inland water or no network gives a quiet "no data" with a Retry button.

**The session's line** (`session_conditions.dart`), under the times on the trip page, reads like "NE wind, about 20 km/h · mostly clear · small chop". It's worked out on the phone, and no photo is read or sent:

- **Wind direction** comes from the boat's own drifts when there are at least 3 clear ones (4 to 30 min, 100 m or more) that agree with each other, else from the weather record. If the drifts are over 90° off the record, it may be a current, so no direction is given.
- **Wind strength** is the record's, to the nearest 5 km/h, as a range if it changed by 10 or more.
- **Cloud** is the record's, with high cloud counted at 40%, since it's thin and the record overstates it.
- **Chop** is worked out from the wind and the open water upwind of the boat, and left out where the map runs out before the shore, such as at sea.

It was tried on five Bemm sessions from February 2023, all in fine weather. The words for grey skies and rough water, and where each begins, are guesses until there's a day to check them against. The nearest official wind station is about 50 km away, so the strength is unchecked too.

## Tested on the real phone

On 2026-11-11, on a Galaxy S21 (SM-G991B, Android 15), with the logger on COM3 in Transfer mode:

- The app installed and ran with `flutter run`.
- Allowing Nearby devices worked.
- The scan found **GPS Logger** by its service UUID and connected.
- The MTU went to 247. HELLO came back as protocol v1 with 239-byte chunks.
- LIST reported `gps20261111.csv` (683 bytes).
- GET came through intact, with CRC `7ee26532` matching.
- The file was stored, and CONFIRM was accepted, so the logger moved the file to `/uploaded`.
- The file's 7 real track points became a trip, "Wed 11 Nov, 2:01 pm, 3 min, 134 m", on the home screen.
- The first attempt was closed after the import but before CONFIRM. The second sync recognised the file as already stored and only confirmed it, which is the designed recovery.
- That first attempt exposed two races in cancelling a sync, both now fixed (commit `b0bf3c0`). A cancel during the Bluetooth connect was missed. A cancel while a file was being saved could disconnect before CONFIRM. Now a file that has started saving always gets its CONFIRM before the run stops. This fix hasn't been run on the phone yet.
- The app restarting during testing was `flutter run` installing a new build (Android logs it as a force stop), not a crash. No Dart exception or native crash was logged.
- After the first sync the home screen didn't refresh. A `setState` call handed Flutter a Future. Debug builds reject that before redrawing, so after a database change home only caught up when something else redrew it. The layout test found this when the trip meter was added, and it's fixed.
- The trip screen's stats tiles overflowed by 5.9 px on the S21 (font scale 1.1). They now sit two to a row and size to their content. The layout test also found, and I fixed, overflows at larger fonts in the condition chips, the season card on home, the download ring, the trip title row and the replay banner. None of these fixes has been seen on the phone yet.

## What's next

- **Real trips.** Real files need a day on the water: long transfers (about 2 MB, 2–6 min), many catches, photos and conditions.
- **Catch details.** Species, length, kept or released, and notes, as the proposal describes.
- **Offline map packs** for the usual water. MapLibre supports offline regions.
- **Tides.** These need a licensed source (see the proposal's risks).
- **iOS.** Run `flutter create --platforms ios .` in `app/`, add the Bluetooth and photo usage strings, and test the background rules.
- **Automatic background sync** (milestone 4). It needs firmware changes, described below.

## Design: automatic background sync (milestone 4, not built)

The goal: the phone syncs when it comes near the logger, with nobody pressing anything.

### On the phone

1. **Pair once** with `CompanionDeviceManager.associate()`. Use an `AssociationRequest` with a `BluetoothLeDeviceFilter` on the service UUID `1f5f0001-…`, which brings up the system's own device picker. Association gives the app background privileges for this one device, with no location permission.
2. Implement a **`CompanionDeviceService`** and call `startObservingDevicePresence()`. Android 13+ wakes the service with `onDeviceAppeared` when the logger's advertisement is seen, even when the app isn't running.
3. In `onDeviceAppeared`, start a **foreground service** of type `connectedDevice`, which needs `FOREGROUND_SERVICE_CONNECTED_DEVICE`. It shows the notification "Syncing trip…" and runs the same `LoggerSession` code through a background Flutter engine or a headless isolate. When it finishes, it posts "Trip synced: 4 h 12 m, 23 km, 6 fish" and stops itself.
4. Add the manifest entries: `REQUEST_COMPANION_RUN_IN_BACKGROUND`, `REQUEST_COMPANION_USE_DATA_IN_BACKGROUND`, the service declaration with `BIND_COMPANION_DEVICE_SERVICE`, and `POST_NOTIFICATIONS`.

### What the firmware would need

Since protocol version 6 the logger always advertises, and serves files while it logs (points 1 and 3 below are done, in the data streams' own way). For background sync:

1. **Advertise in Logging mode too.** Use a slow connectable advertisement, for example every 1–2 s, with the same service UUID. Advertise only when there's something to send, or only when the boat is stopped (speed below 2 km/h for 5+ min). That avoids radio use while fishing and lets the phone sync at the ramp.
2. **Say what's waiting, in the advertisement.** Add manufacturer data with a version byte, the number of files waiting, the total bytes waiting, and a "trip ended" flag. The phone can then skip connecting when there's nothing new. Use a test company ID (0xFFFF) for personal use.
3. **Serve files while logging.** GET of today's file has to be safe while new rows are being appended. Flush first, then send a snapshot up to the size reported in BEGIN. CONFIRM of today's file has to keep logging correctly: move the bytes sent so far to `/uploaded` and keep appending new rows to a fresh `/gpsYYYYMMDD.csv`. The existing append-on-move rule already handles the second half. Alternatively, never CONFIRM today's file until the day changes or the trip has ended.
4. **Add security, because it would always be advertising.** Require an LE Secure Connections bond before CONFIRM (and ideally GET). The logger could show a 6-digit passkey on its screen the first time. Store the bond in NVS. That stops a stranger's phone from emptying the card.
5. **Optionally, a status characteristic.** A read-only characteristic with today's catches, distance and battery would let the phone show "on the water" information without a transfer.
6. **Mind the power.** Advertising at 1–2 s intervals costs little next to the GPS. The logger should still stop advertising after, say, 10 min without a connection in Logging mode, until the next stop.

The protocol itself (HELLO, LIST, GET, CONFIRM) wouldn't change. The phone side already handles everything after the connection.
