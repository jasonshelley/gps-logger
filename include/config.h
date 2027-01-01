#pragma once
// All pins and tuning constants in one place.
//
// Board: Waveshare ESP32-C6-LCD-1.47. Pin facts are from Waveshare's schematic
// (ESP32-C6-LCD-1.47_schemetics.pdf). Header U2 brings out IO0-IO5, IO9 (BOOT),
// IO18-IO20, IO23, TXD and RXD.
//
// Used on the board itself (don't wire anything else to these):
//   LCD   MOSI 6, SCLK 7, CS 14, DC 15, RST 21, backlight 22
//   SD    CS 4, MISO 5 (MOSI/SCLK shared with the LCD; both have 10k pull-ups)
//   RGB LED 8, BOOT button 9, USB D-/D+ 12/13
// ESP32-C6 strapping pins: 4, 5, 8, 9, 15. GPIO 0/1 can take a 32 kHz crystal,
// but this board doesn't fit one (its only crystal is the 40 MHz on XTAL_P/N).

#include <stdint.h>

// ---- Display (ST7789, 172 x 320) ----
#define PIN_SPI_MOSI      6
#define PIN_SPI_SCLK      7
#define PIN_SPI_MISO      5   // only the SD card drives MISO
#define PIN_LCD_CS        14
#define PIN_LCD_DC        15
#define PIN_LCD_RST       21
#define PIN_LCD_BL        22

// ---- Status light: the board's RGB LED, a WS2812B (src/status_led.h) ----
#define PIN_RGB_LED       8
// The order the LED takes its colours in: red first, not the WS2812B's usual
// green first (on the board with GRB, "no fix" looked green, 2026-12-24). The
// start-up check should go red, yellow, green.
#define LED_ORDER         LED_COLOR_ORDER_RGB
#define LED_LEVEL         255   // 0-255; full, so it has a chance in daylight
#define LED_PULSE_MS      400   // each pulse, from dark to dark
#define LED_STEP_MS       600   // from pulse to pulse within a group of one, two or three
#define LED_GROUP_MS      4000  // from group to group
#define LED_BLINK_MS       500   // blue, blinking: something is going to or from the phone
#define LED_TRANSFER_HOLD_MS 1000 // it goes on this long after the last of it
#define LED_CHECK_MS      500   // each colour of the start-up check

// ---- SD card (same SPI bus) ----
#define PIN_SD_CS         4
#define SD_SPI_HZ         20000000

// ---- GPS (UART1, NMEA, 9600 8N1) ----
#define PIN_GPS_RX        19  // ESP RX  <- GPS TX
#define PIN_GPS_TX        18  // ESP TX  -> GPS RX
#define GPS_BAUD          9600
// GPS power switch (docs/battery-poc.md, "GPS power switch"): a PNP transistor
// (BC327) with emitter on 3V3, collector to GPS VCC, base to this pin through 1k,
// and 10k from base to 3V3. The pull-up keeps the GPS off whenever the pin isn't driven:
// at reset, in deep sleep and on a board without the switch fitted the pin is
// just unconnected. Driving it LOW turns the GPS on. GPIO 23 is the last spare
// header pin (GPIO 20 is kept for the charger's PGOOD) and isn't a strapping pin.
#define PIN_GPS_POWER     23

// ---- Buttons and switch: active low to GND, internal pull-ups ----
// GPIO 1-3 are on header U2, have nothing else attached, and aren't strapping pins.
// Catch buttons, in angler order: button 1 is angler 1 (see /anglers.txt).
// More buttons go here when there are pins for them (up to MAX_ANGLERS).
// Button 1 is the membrane switch's green button, on GPIO 1; button 2 is its
// yellow button, on GPIO 2. The ribbon plugs onto the header in the order green,
// yellow, red, earth = IO1, IO2, IO3, GND (green is Jason's, and he's angler 1).
#define ANGLER_BUTTON_PINS { 1, 2 }
// The player colour for each catch button: purple, then light blue (Jason,
// 2026-12-24). Kept clear of red, yellow and green, which mean the logger's
// status (status_led.h), and not tied to the buttons' own colours. The screen
// shows a button's angler in this colour whatever colour the app gave that
// person. 0xRRGGBB, one per entry in ANGLER_BUTTON_PINS.
#define ANGLER_BUTTON_COLOURS { 0x7440B4, 0x2FA0D8 }
// Power button (soft power-off, docs/battery-poc.md "Soft power-off"): a push
// button from GPIO 3 to GND. GPIO 3 is one of the C6's LP pins (0-7), the only
// ones that can wake it from deep sleep. It replaces the old mode switch input.
#define PIN_POWER_BUTTON  3
// The board's BOOT button. Held at reset it starts the ROM bootloader; after
// boot it's a plain input (external pull-up) that does what the power button does:
// a press wakes the screen and steps through the pages, a hold switches off.
// GPIO 9 isn't an LP pin, so it can't wake the chip: RESET turns it on again.
#define PIN_BTN_BOOT      9

#define BUTTON_DEBOUNCE_MS    50
#define BUTTON_HOLD_MS        2000  // a catch button held this long undoes that angler's last catch
// Power button: hold this long to switch off. Pressed briefly, it does what a
// BOOT press does (wakes the screen, steps through the screen pages).
#define POWER_OFF_HOLD_MS     3000
// Switched off, any button wakes the chip (GPIO 1-3 are all LP pins). The
// screen lights at once with a bar that fills while the button is held; it
// turns on only if the button is still down this long after the wake. Let go
// sooner (a knock in a bag) and it goes straight back to sleep.
#define POWER_ON_HOLD_MS      1000
// Auto-off: inside the home area (or with no GPS fix this start), on battery,
// with no movement (the movement rule), no button press and no phone for this
// long, the logger switches itself off. Outside the home area it never does.
// The screen warns for AUTO_OFF_WARN_MS first, and any button keeps it on. 0 = never.
#define AUTO_OFF_MS           (60UL * 60 * 1000)
#define AUTO_OFF_WARN_MS      60000
// The home area (src/home_area.h) is the trip meter's home. HOME_FILE is where
// beta b137 kept its own; it's taken over once. A radius left out (console
// "home here") is HOME_DEFAULT_RADIUS_M.
#define HOME_FILE             "/home.txt"
#define HOME_DEFAULT_RADIUS_M 100
// With no home area set, a good fix this recent counts as away (outdoors,
// maybe on the water), so the logger stays on; an older one may switch off.
#define HOME_UNSET_FIX_STALE_MS (10UL * 60 * 1000)

// ---- Anglers: names and colours, set by the phone app, kept on the card ----
#define MAX_ANGLERS           4
#define ANGLER_NAME_MAX       12
#define ANGLERS_FILE          "/anglers.txt"
#define ANGLERS_TMP_FILE      "/anglers.tmp"

// ---- Fix quality and the log rule (requirements Q6, Q7) ----
#define MAX_HDOP                  5.0   // "has lock", catches and the fence/move rules need HDOP <= this

// ---- Home geofence and trips (src/geofence.h, docs/metrics.md "Trips") ----
#define FENCE_DEFAULT_RADIUS_M   100   // the app's starting radius for a new home
#define FENCE_MARGIN_M           100   // a trip starts this far past the circle's edge ...
#define FENCE_LEAVE_FIXES        30    // ... after this many good fixes in a row out there (about 30 s)
#define FENCE_EDGE_FIXES         5     // the status light shows the edge of home after this many past the circle, or back in it
#define FENCE_RETURN_FIXES       30    // and ends after this many in a row back inside the circle
// The base (base_spot.h): where the logger spent the night. Away from home it
// works like the home circle, and nights at the same base make a trip.
#define BASE_STILL_M             50    // a spot is the base once the logger stays within this ...
#define BASE_STILL_S             300   // ... for this long, once a night, between sessions
#define BASE_AWAY_STILL_S        7200  // ... or this long if a session is still under way
#define BASE_SAME_PLACE_M        1000  // a new night's base this close to the last is the same place
// Every fix the GPS sends (1 a second) is logged as it is, whatever its HDOP.
// There's no log rule any more: noise is left to the rules that read the track.
#define LOCK_TIMEOUT_MS           5000  // "has lock" = a good fix within this long
#define NOT_SAVING_AFTER_MS       10000 // no point saved for this long: the trip strip says so (src/save_state.h)
#define GPS_COMMS_TIMEOUT_MS      1000  // "comms OK" = a byte from the GPS within this long

// Track points more than 15 minutes apart are in separate segments (the logger
// was off or had no good fix in between). The movement rule's constants, this
// gap among them, are in src/move_meter.h, since the native tests build that
// file without this one. The phone page splits GPX segments at the same 15 min.

// ---- Writing to the card (docs/data-format.md) ----
// Every row is written as it's logged, so switching off loses at most one row.
// Rows wait in RAM only while the card is failing or a phone's command is working on
// its folders; the oldest go first when full.
#define LOG_BUFFER_ROWS       64
#define LOG_ROW_MAX           192
// Power rows: battery voltage every minute, or every 10 s once it's at or
// below BATT_LOW_MV, so the data shows closely when the logger browns out.
#define POWER_LOG_INTERVAL_MS     60000
#define POWER_LOG_LOW_INTERVAL_MS 10000

// ---- Time zone (Q8) ----
// Local time is that of the zone the logger is in (src/tz_map.h). This one, Sydney
// and Melbourne, is only for a logger that has never had a fix.
#define LOCAL_TZ              "AEST-10AEDT,M10.1.0,M4.1.0/3"

// ---- Screen ----
#define CATCH_BANNER_MS       10000
// Where the catch page's time-of-day background reckons the sun from until the GPS
// has had a fix this start (Sydney).
#define SUN_DEFAULT_LAT       -33.87
#define SUN_DEFAULT_LON       151.21
#define PAGE_TIMEOUT_MS       30000     // the Details page goes back to Catches after this long
#define UI_SLOW_REFRESH_MS    1000
#define UI_FAST_REFRESH_MS    500       // logger screen, details page seconds, update progress
// The screen is on for SCREEN_ON_MS after any button press and during a firmware
// update, then dims, or goes off altogether, backlight and panel, if the dim
// level is 0. The status light carries on. Both levels are set in the app (Settings >
// Dev, screen_levels.h); these are what they start as. The backlight is the biggest load we control: about 1 mA per percent
// (bench, 2026-11-30: 135 mA logging at 90 %, and 50 mA at the 15 % it used to dim to).
#define BACKLIGHT_BRIGHT_PERCENT 90
#define BACKLIGHT_DIM_PERCENT    10  // the lowest Jason could read (2026-12-29)
#define SCREEN_ON_MS             30000
#define SCREEN_SHOW_DIM_MS       4000   // a dim level just set in the app is shown this long
#define LCD_WAKE_MS              120    // the panel's own time to settle after sleep (ST7789 datasheet)

// ---- Power ----
// 80 MHz is plenty for 1 Hz GPS, a small screen and BLE, and draws less than the default 160.
#define CPU_FREQ_MHZ          80
#define LOOP_IDLE_MS          10        // main loop sleep between passes (1 ms while sending to the phone)

// ---- Battery voltage (docs/battery-poc.md) ----
// 100k from the 5V pin to GPIO 0, 100k from GPIO 0 to GND, 100 nF across the lower one.
// GPIO 0 is ADC1 channel 0 and isn't a strapping pin.
#define PIN_BATT_ADC          0
#define BATT_DIVIDER          2.0f      // (100k + 100k) / 100k
#define BATT_CALIBRATION      1.000f    // multimeter reading / logger reading, once, if they differ
#define BATT_SAMPLES          16        // averaged per reading
#define BATT_SAMPLE_MS        1000
#define BATT_MIN_PLAUSIBLE_MV 2500      // below this: no divider fitted, show "--"
#define BATT_EXTERNAL_MV      4350      // above any Li-ion cell: USB or charger, show "USB"
// The gauge learns from readings taken once the screen has been off this long
// (battery_gauge.h); bright for longer than the fallback, it uses the bright
// reading plus the measured sag instead.
#define BATT_SETTLE_MS        30000
#define BATT_STEADY_FALLBACK_MS (10UL * 60 * 1000)
// After a charge the voltage sinks back for a while: the gauge waits this long.
#define BATT_CHARGE_SETTLE_MS (10UL * 60 * 1000)
#define BATT_LOW_MV           3500      // power rows every 10 s at or below this
// Low battery: the knee of the discharge curve (2026-11-30 run to empty: about
// 3 h left at 3.45 V, then the cell falls away fast). At or below this for
// BATT_WARN_HOLD_MS on battery, the level shows orange and a "Battery low"
// notice comes up once (again only after the battery has been back above
// BATT_WARN_CLEAR_MV, i.e. recharged or swapped).
#define BATT_WARN_MV          3450
#define BATT_WARN_CLEAR_MV    3600
#define BATT_WARN_HOLD_MS     60000
#define BATT_WARN_NOTICE_MS   15000
#define BATT_CRITICAL_MV      3350      // shown red: the 3.3 V rail is about to sag
// Safe shutdown: on battery at or below this for BATT_SHUTDOWN_HOLD_MS, the
// logger switches itself off (the same soft-off as the power button). Woken on
// a flat battery, it shows "Battery flat" and goes straight back to sleep.
// It stops in an orderly way, well before the battery's protection board cuts the
// power (about 2.4 V). 0 = off: the logger runs until it browns out.
// Off, the logger draws about 0.5-2.5 mA (estimate): the GPS is cut by its
// transistor switch (PIN_GPS_POWER), the screen sleeps and the chip is in deep
// sleep. Without the switch fitted, the GPS keeps drawing about 40 mA.
#define BATT_SHUTDOWN_MV      3300
#define BATT_SHUTDOWN_HOLD_MS 60000

// ---- Bluetooth LE ----
// On from start to switch-off, so the phone finds the logger whenever the app is open.
#define BLE_DEVICE_NAME       "GPS Logger"
#define BLE_ADVERT_UNITS      1600   // between adverts, in 0.625 ms: 1 s. Slower saves power, and is found later
#define BLE_ADVERT_CHECK_MS   5000   // with no phone connected, how often to check it's still advertising
#define BLE_STUCK_MS          120000 // it won't advertise any more for this long: restart the logger
#define BLE_IDLE_MS           (5UL * 60 * 1000)  // a connected phone that asks for nothing for this long is let go

// ---- Firmware updates over Bluetooth (src/ota.cpp, docs/releases.md) ----
#define OTA_MIN_BATT_MV       3700   // on battery, refuse to start an update below this
#define OTA_SELFTEST_MS       60000  // new firmware must pass its self-test this long after starting
#define WATCHDOG_MS           120000 // the program frozen this long: restart
#define OTA_MAX_TRIAL_BOOTS   3      // starts allowed to pass it, then back to the old firmware
#define OTA_SLOT_SWITCH_HOLD_MS 3000 // both catch buttons held this long at power-on: boot the other firmware

// ---- Serial console ----
#define CONSOLE_BAUD          115200
#define CONSOLE_LINE_MAX      96
