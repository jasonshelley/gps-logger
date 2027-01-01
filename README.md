# ESP32-C6 fishing GPS logger

A handheld GPS logger on a Waveshare ESP32-C6-LCD-1.47. It records the boat's track, catches and battery to an SD card and never deletes them; a button per angler marks each catch (hold it to undo). The Big League app syncs whatever it doesn't have yet over Bluetooth LE whenever it's opened nearby, while the logger goes on recording.

- Requirements and decisions: [docs/requirements.md](docs/requirements.md)
- Data on the card: [docs/data-format.md](docs/data-format.md)
- Bluetooth protocol: [docs/ble-protocol.md](docs/ble-protocol.md)
- Phone app: [docs/app.md](docs/app.md)
- Pins and tuning constants: [include/config.h](include/config.h)

## Hardware

| Part | Notes |
|---|---|
| Waveshare ESP32-C6-LCD-1.47 | ESP32-C6 with in-package flash (the schematic says C6FH4, 4 MB; Jason's unit is a C6FH8, 8 MB). 172 × 320 ST7789 LCD, microSD slot, USB-C. The build uses a 4 MB layout, which runs on either |
| GPS receiver | Any NMEA receiver at 9600 baud, 8N1 |
| Membrane switch, red / yellow / green | Green and yellow are the catch buttons for anglers 1 and 2 (Jase and Matt unless the app renames them); red is the power button |
| microSD card | FAT32 |
| USB power bank | Powers it through the USB-C port. For a built-in battery, see [docs/battery-poc.md](docs/battery-poc.md) (two 18650s and a USB-C charger) |

### Wiring

The board has two rows of header pins, one along each long side. Waveshare's schematic (`ESP32-C6-LCD-1.47_schemetics.pdf`) calls the header U2 and numbers it like a chip: pins 1–9 run down one side, and pins 10–18 run back up the other. So pin 1 is opposite pin 18, and pin 9 is opposite pin 10.

The schematic doesn't show which end is nearest the USB-C port, or which face of the board it's drawn from. **Go by the pin labels printed on your board**, not by counting from an end.

Everything except the two GPS data wires goes on the **IO0–IO5 / 5V / GND / 3V3 row**.

| Row A (U2 pins 1–9) | Use | Opposite | Row B (U2 pins 18–10) | Use |
|---|---|---|---|---|
| 1 · BOOT (IO9) | – | ↔ | 18 · IO5 | – (SD MISO) |
| 2 · IO18 | **GPS RX** (ESP TX) | ↔ | 17 · IO4 | – (SD CS) |
| 3 · IO19 | **GPS TX** (ESP RX) | ↔ | 16 · IO3 | **Power button** (red) |
| 4 · IO20 | spare | ↔ | 15 · IO2 | **Catch button 2** (yellow) |
| 5 · IO23 | **GPS power switch** (via 1k to the BC327 base) | ↔ | 14 · IO1 | **Catch button 1** (green) |
| 6 · USB_N | – | ↔ | 13 · IO0 | **Battery level** (divider) |
| 7 · USB_P | – | ↔ | 12 · 3V3 | GPS power, through the transistor switch |
| 8 · RXD | spare | ↔ | 11 · GND | **Ground** |
| 9 · TXD | spare | ↔ | 10 · 5V | GPS power (if 5 V) |

All three buttons are active low: wire each between its GPIO and GND. The internal pull-ups are on, so no resistors are needed.

| Function | GPIO | Row | Label | Connect to |
|---|---|---|---|---|
| Catch button 1 (green) | **1** | B | IO1 | button → GND |
| Catch button 2 (yellow) | **2** | B | IO2 | button → GND |
| Power button (red) | **3** | B | IO3 | button → GND. Hold 3 s = off, hold 1 s = on (any button turns it on; see Power below) |
| Ground | – | B | GND | GPS GND, and the common side of all three buttons |
| GPS power | – | B | 3V3 | BC327 emitter; its collector goes to GPS VCC |
| GPS power switch | **23** | A | IO23 | 1k to the BC327 base, with 10k from base to 3V3 (see docs/battery-poc.md) |
| GPS TX → ESP RX | **19** | A | IO19 | GPS module TX |
| ESP TX → GPS RX | **18** | A | IO18 | GPS module RX |

"Row A" and "Row B" are names used only in this README, not markings on the board.

**Why GPIO 1, 2 and 3:** the schematic shows nothing else on them. They aren't strapping pins (on the ESP32-C6 those are 4, 5, 8, 9 and 15). GPIO 0 and 1 can take a 32 kHz crystal, but this board doesn't fit one, so GPIO 1 is free. GPIO 0–7 are also the chip's LP pins, the only ones that can wake it from deep sleep, which is why the power button is on GPIO 3.

**Don't use these GPIOs** (these are GPIO numbers, not header pin numbers):

- GPIO 4 and 5 (labels IO4, IO5): SD CS and MISO, which are also strapping pins. The old sketch had the buttons here.
- GPIO 6, 7, 14, 15, 21, 22: the LCD. Not on the header.
- GPIO 8: the RGB LED (the [status light](#status-light)). Not on the header.
- GPIO 9 (label BOOT): the BOOT button, which does what the power button does while the logger is on. Nothing needs it, so it can be shut in the box.
- GPIO 12 and 13 (labels USB_N, USB_P): USB.

IO20 and the TXD/RXD pins are spare (IO0 reads the battery, IO3 is the power button, IO23 switches the GPS's power, IO20 is kept for the charger's PGOOD).

## Building

You need [PlatformIO](https://platformio.org/). Either install the VS Code extension, or install the CLI with `pip install platformio`.

```bash
pio run
```

The first build downloads the pioarduino platform (Arduino core 3.3.12 for the ESP32-C6), the RISC-V toolchain and the libraries. That's about 1 GB.

**On Windows:**

- The ESP32 core has file paths up to 260 characters long. That's too long even under `C:\Users\<you>\.platformio` unless Windows long paths are turned on. Either turn on long paths (an admin setting: `LongPathsEnabled` = 1), or give PlatformIO a short core folder before building. On this machine the build uses `C:\pio`:

  ```powershell
  $env:PLATFORMIO_CORE_DIR = "C:\pio"
  ```

- Run `pio` from PowerShell or cmd, not Git Bash. pioarduino's tool installer refuses to run under MSYS/MinGW, and if it doesn't run, the compiler isn't set up (`riscv32-esp-elf-gcc is not recognized`).

On this PC, [tools/pio.ps1](tools/pio.ps1) does both: it uses PlatformIO from `C:\pio\venv` with the core in `C:\pio`. From the project folder in PowerShell:

```powershell
.\tools\pio.ps1 run
.\tools\pio.ps1 run -t upload --upload-port COM3
```

A clean build uses about 28% of RAM (92 KB) and 1.23 MB of the 3 MB app partition. Each build writes the git commit to `include/fw_version.h` (not in git) for the details page; a `+` after it means the firmware had uncommitted changes.

Pinned versions (see [platformio.ini](platformio.ini)):

| Package | Version |
|---|---|
| pioarduino platform-espressif32 | 55.03.312-1 (Arduino core 3.3.12, ESP-IDF 5.5.5) |
| lvgl/lvgl | 8.3.11 |
| ress997/TinyGPSPlusPlus | 0.0.4 |
| h2zero/NimBLE-Arduino | 2.5.2 |

The official PlatformIO espressif32 platform only has Arduino core 2.x, which doesn't support the ESP32-C6, so the project uses the community [pioarduino](https://github.com/pioarduino/platform-espressif32) platform. The project's own LVGL config is [include/lv_conf.h](include/lv_conf.h).

## Flashing

Plug the board into the PC with USB-C, then:

```bash
pio run -t upload
```

If the upload can't connect, hold **BOOT**, tap **RESET**, release BOOT, and try again. Then tap RESET to run.

To watch the console:

```bash
pio device monitor
```

The logger never waits for a computer. It boots and logs the same with or without USB connected.

## Using it

### Logging mode

The logger reads the GPS and writes every fix it sends, about one a second, exactly as it came, whatever its HDOP. Noise (under a roof, say) is left to the rules that read the track: the movement rule, the home fence and the base in [docs/metrics.md](docs/metrics.md).

Each catch button belongs to an angler: button 1 (green) is the first angler, button 2 (yellow) the second (see [Anglers](#anglers)). On the screen each button's angler has a player colour, purple for button 1 and light blue for button 2, whatever colour the app gives that person. They're kept clear of red, yellow and green, which mean the logger's status (`ANGLER_BUTTON_COLOURS` in `config.h`).

- **Press** a catch button: a catch record is written as you let go, at the current position, and a banner in the button's colour shows their new count and "Saved. Hold 2 s to undo" for 10 s (a BOOT or power press closes it and shows the details page). If the current fix is poor, the catch uses the last good fix and records how old it is. The banner turns red with "NOT SAVED" if the card write failed. This works the same with the screen dim: the catch is logged and the screen brightens, so a catch is never lost to a dark screen.
- **Hold** a catch button for 2 s: undoes that angler's most recent catch. The grey banner says "undone" with the new count, or "nothing to undo". Holding again undoes the catch before that, back to the last switch-on. The catch row stays in the log; an undo row after it cancels it (see [docs/data-format.md](docs/data-format.md)).

Every row is written to the card as it's logged, so switching off loses at most one row. The logger also records battery voltage every minute (every 10 s when low), in both modes.

### Logger screen

Two pages. **Catches** is the one it stays on:

- **Along the top**: local time where the logger is (`SD ERROR` if the card isn't working) and the battery percentage (orange when low, red when nearly flat; `USB` on an external supply, `CHG` or `FULL` on charge).
- **A badge per angler** with their big catch count, in their player colour (purple, light blue).
- **Along the bottom**: the trip's time and distance, or `AT HOME`. If nothing is being saved it says why instead.

**Details** is a press of BOOT or the power button away, and goes back to Catches after 30 s or on the next press. With one, three or four anglers Catches has a coloured tile each and no strip along the bottom.

- **The border is the health light**, in the same colours as the [status light](#status-light).

A catch press shows a banner in the angler's colour with their new count and the undo hint for 10 s (red with `NOT SAVED` if the card write failed).

### Status light

The board's RGB LED shows the logger's state from a distance. The **colour** is the GPS:

| Colour | Means |
|---|---|
| Red | A fault: the GPS isn't answering, or the card has failed |
| Yellow | The GPS is answering but has no position |
| White | A position, but a rough one (HDOP over 5). It's saved, but doesn't start or end a trip |
| Green | A good position (HDOP 5 or less) |

The **number of pulses**, every 4 s, is the trip:

| Pulses | Means |
|---|---|
| One | At home |
| Two | The edge of home: past the circle but no trip yet, or just back inside it |
| Three | On a trip |

While a phone is connected it's blue instead: steady, or blinking twice a second while a sync or a firmware update is going across. The GPS colours come back when the phone lets go, which the app does 2 minutes after the last thing it did, or when it's closed.

The LED is on the back of the board, so from the front only its glow can be seen, and a closed box hides it. With no home set there is always a trip, so it's always three pulses. When the logger starts, the LED shows red, yellow, white and green for half a second each, to check the colours. It's dark when the logger is switched off. To measure its current, `led red` (or yellow, green, blue, white, off) on the console holds it steady, and `led auto` goes back to pulsing.

**Screen:** on for 30 s after any button press and during a firmware update, then dim (10%) to save the battery (`SCREEN_ON_MS` in `config.h`). Both levels are set in the app (Settings, Dev), and a dim level of 0 turns the screen off altogether. It also comes on by itself for a battery warning, when a charge starts or ends, and for the auto-off countdown. Logging carries on and the status light keeps pulsing, which is how to tell a dark logger from one that's switched off. The screen comes on, or brightens, as a button goes down. A catch button still logs its catch, dark or not; BOOT and the power button only turn the screen on. Some power banks switch themselves off below 50–100 mA, which the logger now draws less than.

**BOOT button** (on the board): a press while the screen is dim or off only brightens it. A press while it's on shows the **details page** for 30 s, and another press goes back: date, time with seconds, satellites tracked of visible, HDOP, latitude and longitude, points logged this trip, card state, battery, how long it has run on this pack, when today's trip started, and the firmware's git commit. Holding it for 3 s switches the logger off, as the power button does (see [Power](#power)), so a board with no buttons wired up can still be switched off. It can't switch it back on, because GPIO 9 can't wake the chip from deep sleep: tap **RESET** for that. It never logs anything. (Holding BOOT while resetting still starts the bootloader for flashing.)

### Trip meter

The screen's trip depends on whether a **home** is set (The Big League > Settings > Home: tap the map at the ramp or marina; the logger gets it at the next sync):

- **With a home**, a trip is the time away from it. It starts once 30 good fixes in a row (about 30 s) are more than 100 m past the home circle (100 m radius to start), and ends once 30 in a row are back inside. Poor fixes are skipped, and the 100 m margin keeps a logger indoors by a window from ever starting a trip. At home the card says **Last trip** and keeps showing it until the next one starts. See [docs/metrics.md](docs/metrics.md#trips).
- **With no home**, the trip is the day: it starts from zero with the first track point or catch of a new local day.

Either way it carries on through switch-offs and syncs.

The trip is kept on the logger itself (NVS): catches are saved as they happen, and distance and time on the water every 5 minutes and when it switches off, so pulling the power costs at most a few minutes of distance. Undo works on catches since the last switch-on; earlier ones still count but can't be undone from the logger. The logger needs nothing from the app for this; the app works out trips, totals and tracks for itself from the data on the card.

| Shows | Counts this trip |
|---|---|
| each angler | catches, less the ones undone |
| distance | metres moved |
| time (h:mm) | time on the water |

Both follow the movement rule in [docs/metrics.md](docs/metrics.md), which the phone app uses too. A move only counts once the position has gone at least 25 m from where it was (more at a worse HDOP) and stayed out for 30 s, so GPS jitter while the logger sits still adds nothing. Time on the water runs from the first move to the last in each stretch of logging, so time at anchor between moves counts, but time on a desk, or waiting at the ramp before setting off, doesn't. A gap of over 15 minutes (logger off, in Transfer mode or without a fix) starts a new stretch, and neither the time nor the straight line across the gap counts.


### Power

The logger is meant to stay connected to its battery, and the power button turns it on and off:

- **Off:** hold the power button, or BOOT on the board, for 3 s. The screen says "Switching off", and the logger writes a `power_off` event, cuts the GPS's power (the transistor switch on GPIO 23), puts the screen to sleep and goes into deep sleep. Estimated draw switched off: 0.5–2.5 mA.
- **On:** hold any button (red, green or yellow) for about a second. The screen lights straight away with a green bar that fills while you hold; when it's full the logger is on. Let go sooner (a knock in a bag) and it goes back to sleep. Holding a catch button to turn on doesn't log a catch. Plugging in the battery also turns it on, and so does a tap of the board's RESET button. BOOT can't.
- **A short press** while it's on does what a BOOT press does: if the screen is dim or off it only brightens it; if it's bright it shows the details page.
- **Auto-off:** only at home. At home, on battery, with no movement, no button press and no phone for 1 hour (`AUTO_OFF_MS`), it switches itself off. While a trip is under way it never does, and the hour starts when the trip ends. With no GPS fix since it was turned on (indoors) it counts as home. For the last minute the screen counts down; any button keeps it on.
- **Home:** the same home the trips use (Settings > Home in the app: a point and a radius, sent at the next sync, or `home here` on the console). With no home set, a GPS fix in the last 10 minutes counts as away, so it stays on outdoors and only switches off once it's been indoors a while.
- **Low battery:** below `BATT_SHUTDOWN_MV` it switches off the same way (3300 mV). Turned on with a flat battery, it shows "Battery flat" and goes back to sleep.

The logger restarts itself if its program freezes for 2 minutes (`WATCHDOG_MS`) or its Bluetooth won't advertise any more (`BLE_STUCK_MS`), so a closed box never has to be opened for that.

### Syncing

Bluetooth is on whenever the logger is: it advertises once a second as **GPS Logger**, and there's nothing to press. It goes on recording the track and counting catches while a phone syncs. The app syncs only what it doesn't have; nothing is removed from the card. There's no pairing, so anyone nearby with the app could sync from it. See [docs/ble-protocol.md](docs/ble-protocol.md).

Firmware from before protocol version 6 has a Transfer mode instead: hold BOOT for 2 s to sync, and again to go back to recording.

### Anglers

The logger knows up to 4 anglers, each with a name and a colour, in button order. The phone app sets who is on each button (BLE `SET_PERSON`), or the console: `anglers Jase,blue Matt,orange`. Once set, the logger works on its own. They're saved in `/anglers.txt`; without that file the anglers are Jase (blue) and Matt (orange).

- Names are 1–12 characters: letters, digits, spaces, `-`, `.` and `'`. Colours are blue, orange, green, purple, teal and pink.
- Each person has a permanent id. A catch is logged with the button, the person's id and their name at the time, so button 1 can be different people over the years without mixing up anyone's history.
- This board has 2 catch buttons (`ANGLER_BUTTON_PINS` in `config.h`). A 3rd or 4th angler shows on the screen, but needs a button wired before they can log a catch.

## Files on the card

Everything the logger records is kept on the card in append-only **data streams**, one CSV file per stream per UTC day, and never deleted. The full format, columns and the rules for power cuts are in **[docs/data-format.md](docs/data-format.md)**.

| Path | What |
|---|---|
| `/data/track/YYYY/YYYYMMDD.csv` | GPS track points |
| `/data/events/YYYY/YYYYMMDD.csv` | Catches, undos, boots, the clock being set, mode changes, angler changes |
| `/data/power/YYYY/YYYYMMDD.csv` | Battery voltage, supply, mode and backlight level |
| `/data/<stream>/undated.csv` | Rows from before the GPS gave the time after a boot |
| `/legacy/` | The old `gps*.csv` logs (and `/legacy/uploaded/`), moved here after the first boot copied them into the streams |
| `/anglers.txt` | Who is on each button, one `person_id,name,colour` per line, written when the app sets them. Optional; kept by `rm *` |
| `/readme.txt` | Optional. Printed to the console at boot, and kept by `rm *` |

## Serial console

USB serial at 115200 baud. Type a command and press Enter. Lines over 96 characters are rejected.

| Command | What it does |
|---|---|
| `help` | Lists the commands |
| `status` | GPS comms, lock, fix mode and quality, satellites, HDOP, position, clock (UTC and local), card state, rows waiting and dropped, boot number, the trip, battery, uptime, free heap |
| `ls` / `ls <dir>` | Lists files with sizes, e.g. `ls /data/track/2026` |
| `cat <file>` | Prints a file |
| `tail <file> [n]` | Prints the last n lines (default 10) |
| `rm <file>` | Deletes a file |
| `rm *` | Deletes every file in `/` except `readme.txt` and `anglers.txt`, after you type `yes` |
| `erase-logs` | Bench only: deletes all logged data (`/data` and `/legacy`), after you type `yes`. The app's Start fresh archives them instead (moves them to `/archive/...`); nothing else deletes or moves data |
| `df` | Card size, used and free |
| `anglers` | Lists the anglers in button order, with their ids, colours and catches this trip |
| `anglers <name,colour> ...` | Sets 1–4 anglers, for example `anglers Jase,blue Matt,orange Sam,green`. The same as the app's `SET_ANGLER`. Names can't have spaces here (the app's can) |

File names without a leading `/` are in the root folder, for example `cat data/track/2026/20261130.csv`.

[tools/console.py](tools/console.py) runs commands from PowerShell without a serial monitor. It finds the logger by its USB ID (or takes `--port`). Opening the port resets the board, so it waits for the boot banner first:

```powershell
C:\pioenv\Scripts\python.exe tools\console.py status "tail anglers.txt 5"
```

`--watch 120 --every 30` keeps printing for 2 minutes and sends `status` every 30 s; `--watch 15` on its own just shows the boot log. It doesn't answer `yes` for you: add `yes` as the next command if you mean it.

## Project layout

```
platformio.ini          build config (pinned platform and libraries)
include/config.h        pins and constants
include/lv_conf.h       LVGL 8.3 config
src/main.cpp            setup and main loop, mode switching, auto-off
src/power.*             soft power-off: deep sleep, power-button wake
src/st7789.*            LCD driver (from Waveshare's demo)
src/lvgl_port.*         LVGL display glue
src/ui.*                logger screens
src/gps.*               UART1 + TinyGPSPlusPlus, fix filter, lock/comms state
src/gps_config.*        the GPS module's switchable features (docs/gps-module.md)
src/ubx.*               u-blox messages in and out of the GPS's serial stream
src/clock.*             system clock from GPS, local time where the logger is
src/track_logger.*      track, events and power rows; safe shutdown
src/datalog.*           data streams: per-stream daily files, row-at-a-time writes, boot number
src/rowcheck.*          stream file paths and the per-row check (pure, unit tested)
src/migrate.*           one-off copy of the old gps*.csv logs into the streams
src/trip_meter.*        the screen's trip: time away from home (or the day), kept in NVS
src/geofence.*          the home geofence: when a trip starts and ends
src/move_meter.*        movement rule: distance moved and time on the water (docs/metrics.md)
src/log_reader.*        reads the old gps*.csv rows (for the migration)
src/storage.*           SD mount/retry, listing
src/ble_transfer.*      NimBLE GATT sync service (protocol v5)
src/syncstore.*         per-phone upload logs and the list of segments to sync
src/crc32.*             CRC-32 of each sync piece (the same as the app's)
src/console.*           USB serial console
src/inputs.*            debounced buttons (press and hold) and switch
src/anglers.*           who is on each button: person ids, names, colours (/anglers.txt)
docs/                   requirements, BLE protocol, movement and trip metrics
test/test_metrics/      native unit tests for the movement rule
test-data/              log fixtures for those tests (see its README)
tools/metrics.py        reference implementation of docs/metrics.md
tools/make_fixtures.py  makes the fixtures in test-data/
tools/pio.ps1           runs PlatformIO with this PC's settings
tools/fw_version.py     build step: puts the git commit in include/fw_version.h
tools/console.py        runs serial console commands from the command line
```

## Tests

The movement rule (`src/move_meter.cpp`) and the data stream helpers (`src/rowcheck.cpp`: file paths and the per-row check) have unit tests that run on the PC, including the two log fixtures in `test-data/`:

```
pio test -e native
```

That needs a host C++ compiler (gcc or clang) on the PATH, and has to be run from the project folder so the tests find `test-data/`. The reference implementation gives the same numbers without a compiler:

```
python tools/metrics.py test-data/stationary-desk.csv test-data/moving-noisy.csv
```

## Not yet tested on hardware

`pio run` builds with no warnings in the project's own code, but none of it has run on the board yet. See the bottom of [docs/requirements.md](docs/requirements.md) for the list of things to check on first power-up.
