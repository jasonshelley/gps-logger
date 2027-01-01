// ESP32-C6 fishing GPS logger.
// Requirements: docs/requirements.md. Pins and constants: include/config.h.

#include <Arduino.h>
#include <esp_task_wdt.h>

#include "anglers.h"
#include "battery.h"
#include "ble_transfer.h"
#include "clock.h"
#include "config.h"
#include "console.h"
#include "datalog.h"
#include "demo.h"
#include "gps.h"
#include "home_area.h"
#include "inputs.h"
#include "lvgl_port.h"
#include "migrate.h"
#include "ota.h"
#include "power.h"
#include "screen_levels.h"
#include "screen_power.h"
#include "st7789.h"
#include "status_led.h"
#include "storage.h"
#include "track_logger.h"
#include "trip_meter.h"
#include "ui.h"

#include <lvgl.h>

// Catch buttons, in angler order. Press: a catch. Hold: undo that angler's last catch.
static const uint8_t kButtonPins[] = ANGLER_BUTTON_PINS;
static const int kButtons = sizeof(kButtonPins) / sizeof(kButtonPins[0]);
static_assert(kButtons <= MAX_ANGLERS, "more catch buttons than anglers");
static const uint32_t kButtonColours[] = ANGLER_BUTTON_COLOURS;
static_assert(sizeof(kButtonColours) / sizeof(kButtonColours[0]) == kButtons,
              "ANGLER_BUTTON_COLOURS needs one colour per catch button");
static Button* s_catchButtons[kButtons];

// BOOT, on the board itself: the same as the power button, so the logger can be
// switched off with no buttons wired up. It can't switch it on again (config.h).
static Button s_boot(PIN_BTN_BOOT, BUTTON_DEBOUNCE_MS, POWER_OFF_HOLD_MS);
// Power button: press for the next page, hold to switch off.
static Button s_power(PIN_POWER_BUTTON, BUTTON_DEBOUNCE_MS, POWER_OFF_HOLD_MS);

static uint32_t s_lastSlowUi = 0;
static uint32_t s_lastFastUi = 0;

// ---- Screen: on for a while after something happens, off otherwise (screen_power.h) ----
static ScreenPower s_screen;

static void wakeScreen(uint32_t now) { s_screen.keepOn(now); }
static uint32_t s_dimShownUntil = 0;  // a dim level just set in the app is shown until then, 0 if none

static uint8_t backlight() { return s_screen.lit() && !s_dimShownUntil ? levels::bright() : levels::dim(); }
// Nothing needs drawing.
static bool screenBlack() { return s_screen.off() && !levels::dim(); }

static void updateScreen(uint32_t now) {
  static bool asleep = false;  // the panel
  static uint8_t shown = 255;  // the backlight's level
  bool dimChanged = false;
  if (levels::takeChanged(&dimChanged)) {  // set in the app: show it straight away
    wakeScreen(now);
    s_dimShownUntil = dimChanged ? (now + SCREEN_SHOW_DIM_MS) | 1 : 0;
  }
  if (s_dimShownUntil && (int32_t)(now - s_dimShownUntil) >= 0) s_dimShownUntil = 0;

  ScreenPower::Step step = s_screen.step(now, asleep ? LCD_WAKE_MS : 0);
  if (step == ScreenPower::Step::WakePanel) {
    lcdWake();
    s_lastSlowUi = s_lastFastUi = 0;  // redraw on the next pass, before it's lit
    return;
  }
  if (step == ScreenPower::Step::Light) asleep = false;
  if (backlight() != shown) lcdSetBacklight(shown = backlight());
  if (step == ScreenPower::Step::TurnOff && screenBlack()) {
    lcdSleep();
    asleep = true;
  }
  battery::setBright(s_screen.lit(), now);
}

// ---- Auto-off: at home, no movement, no button and no phone for AUTO_OFF_MS ----
static uint32_t s_lastActivity = 0;
static bool s_autoOffWarning = false;

static void noteActivity(uint32_t now) {
  s_lastActivity = now;
  if (s_autoOffWarning) {
    s_autoOffWarning = false;
    ui::hideNotice();
    Serial.println("[power] auto-off cancelled");
  }
}

static void checkAutoOff(uint32_t now) {
  if (AUTO_OFF_MS == 0) return;
  // Only on battery: on a charger or USB there's no battery to save. Once the
  // cells are full, the hour starts.
  if (battery::source() == battery::Source::Unknown || battery::onCharger()) {
    noteActivity(now);
    return;
  }
  // Away from home it never switches off: the hour starts on getting home.
  home::Where w = home::where(now);
  static home::Where s_lastWhere = home::Where::Unknown;
  if (w != s_lastWhere) {
    Serial.printf("[power] %s -> %s\n", home::whereName(s_lastWhere), home::whereName(w));
    s_lastWhere = w;
  }
  if (w == home::Where::Away) {
    noteActivity(now);
    return;
  }
  uint32_t moved = tracklog::lastMoveMs();
  if (moved && (int32_t)(moved - s_lastActivity) > 0) noteActivity(moved);
  uint32_t idle = now - s_lastActivity;
  if (idle >= AUTO_OFF_MS) {
    char why[32];
    snprintf(why, sizeof(why), "idle at home for %lu min", (unsigned long)(AUTO_OFF_MS / 60000));
    power::off(why);  // never returns
  }
  if (idle >= AUTO_OFF_MS - AUTO_OFF_WARN_MS) {
    static uint32_t s_lastShown = 0;
    uint32_t left = (AUTO_OFF_MS - idle + 999) / 1000;
    if (!s_autoOffWarning || left != s_lastShown) {
      if (!s_autoOffWarning) Serial.println("[power] auto-off warning");
      s_autoOffWarning = true;
      s_lastShown = left;
      char line[40];
      snprintf(line, sizeof(line), "Switching off in %lu s", (unsigned long)left);
      ui::showNotice(line, "Idle at home. Press any button to keep it on.");
      wakeScreen(now);
    }
  }
}

// ---- Low battery: one notice when the battery reaches the knee of its curve ----
static uint32_t s_lowSince = 0;       // on battery at or below BATT_WARN_MV since then, 0 if not
static bool s_lowWarned = false;      // shown for this pack
static uint32_t s_lowNoticeUntil = 0;

static void checkLowBattery(uint32_t now) {
  bool onBattery = battery::source() == battery::Source::Battery && battery::charging() == charge::State::None;
  uint16_t mv = battery::millivolts();
  if (!onBattery || mv >= BATT_WARN_CLEAR_MV) s_lowWarned = false;
  if (onBattery && mv <= BATT_WARN_MV) {
    if (!s_lowSince) s_lowSince = now ? now : 1;
  } else {
    s_lowSince = 0;
  }
  if (s_lowNoticeUntil && (int32_t)(now - s_lowNoticeUntil) >= 0) {
    s_lowNoticeUntil = 0;
    if (!s_autoOffWarning) ui::hideNotice();
  }
  if (s_lowWarned || !s_lowSince || now - s_lowSince < BATT_WARN_HOLD_MS || s_autoOffWarning) return;
  s_lowWarned = true;
  battery::Level lv = battery::level();
  char line[64];
  if (lv.known) snprintf(line, sizeof(line), "About %.0f h left. Head in or swap the battery.", lv.hoursLeft);
  else snprintf(line, sizeof(line), "A few hours left. Head in or swap the battery.");
  Serial.printf("[power] battery low: %u mV\n", mv);
  tracklog::logEvent("battery_low", "", now);
  ui::showNotice("Battery low", line);
  s_lowNoticeUntil = now + BATT_WARN_NOTICE_MS;
  wakeScreen(now);
}

// ---- Charging, told from the voltage (charge_detect.h) ----
// An event for each change, so the synced data shows how well it's told. The
// screen comes on when a charge starts or ends, to show it's been noticed.
static void checkCharging(uint32_t now) {
  static charge::State s_was = charge::State::None;
  charge::State is = battery::charging();
  if (is == s_was) return;
  s_was = is;
  const char* type = is == charge::State::Charging ? "charge_start"
                     : is == charge::State::Full   ? "charge_full"
                                                   : "charge_end";
  char detail[16];
  snprintf(detail, sizeof(detail), "%u mV", battery::millivolts());
  Serial.printf("[power] %s: %s\n", type, detail);
  tracklog::logEvent(type, detail, now);
  if (is != charge::State::Full) wakeScreen(now);
}

static void handleCatchButton(int i, uint32_t now) {
  Button& b = *s_catchButtons[i];
  bool press = b.takePress(), hold = b.takeHold();
  if (!press && !hold) return;
  wakeScreen(now);
  if (i >= anglers::count()) {
    Serial.printf("[btn] button %d has no angler\n", i + 1);
    return;
  }
  if (press) {
    Serial.printf("[btn] %s pressed\n", anglers::get(i).name);
    if (demo::on()) {  // the demo trip only: nothing is logged
      demo::onCatch(i);
      ui::showCatch(i, true, now);
      return;
    }
    bool ok = tracklog::logCatch(i, now);
    ui::showCatch(i, ok, now);
  } else {
    Serial.printf("[btn] %s held: undo\n", anglers::get(i).name);
    ui::showUndo(i, demo::on() ? demo::onUndo(i) : tracklog::logUndo(i, now), now);
  }
}

// GPS fixes and catches, logged as they come.
static void record(uint32_t now) {
  if (gpsrx::poll(now)) {
    GoodFix fix;
    if (gpsrx::currentFix(fix, now)) tracklog::onLocation(fix, now);
  }
  for (int i = 0; i < kButtons; i++) handleCatchButton(i, now);
}

// During the slow jobs a phone can ask for (storage::setMeanwhile): keep recording.
static void meanwhile() {
  feedLoopWDT();
  uint32_t now = millis();
  for (Button* b : s_catchButtons) b->update(now);
  record(now);
}

// If the program ever freezes, it starts again by itself: in a closed box there's
// no reset button. On trial, that counts as a failed start (ota.h).
static void startWatchdog() {
  esp_task_wdt_config_t c = {.timeout_ms = WATCHDOG_MS, .idle_core_mask = 0, .trigger_panic = true};
  esp_task_wdt_reconfigure(&c);
  enableLoopWDT();
}

void setup() {
  // Switched off and woken by a knock on the power button: back to sleep before
  // starting anything.
  power::checkWake();
  // New firmware from an update counts its starts here, before anything that could crash.
  ota::bootCheck();
  startWatchdog();
  setCpuFrequencyMhz(CPU_FREQ_MHZ);  // before anything sets up clocks or baud rates
  // Starting the USB console never waits for a computer to connect.
  console::begin();
  Serial.printf("\nGPS logger starting. Flash %lu MB, free heap %lu bytes\n",
                (unsigned long)(ESP.getFlashChipSize() >> 20), (unsigned long)ESP.getFreeHeap());

  statusled::begin();
  lcdInit();
  lvglInit();

  for (int i = 0; i < kButtons; i++) {
    s_catchButtons[i] = new Button(kButtonPins[i], BUTTON_DEBOUNCE_MS, BUTTON_HOLD_MS);
    s_catchButtons[i]->begin();
  }
  s_power.begin();  // held down from turning on: its release reports nothing
  s_boot.begin();

  battery::begin();
  clk::begin();
  storage::begin();
  anglers::begin();
  home::begin();
  datalog::begin();                // this boot's number, for the events and power rows
  tracklog::begin();               // the boot event; starts the trip
  if (power::wokeByButton()) tracklog::logEvent("power_on", "button", millis());
  ota::logBoot();  // why the last update was rolled back, if it was
  // Turned on with a flat battery: say so, and go back to sleep.
  if (BATT_SHUTDOWN_MV > 0 && battery::source() == battery::Source::Battery &&
      battery::millivolts() <= BATT_SHUTDOWN_MV) {
    ui::showNotice("Battery flat", "Charge it, then press the power button");
    lv_refr_now(nullptr);
    delay(3000);
    power::off("battery flat");
  }
  migrate::run();                  // old gps*.csv logs into the data streams, once
  tracklog::logAnglers(millis());  // who is on each button, as of this boot
  ui::begin();
  gpsrx::begin();
  storage::setMeanwhile(meanwhile);
  bletx::start();

  wakeScreen(millis());
  noteActivity(millis());
  Serial.printf("CPU %lu MHz, free heap %lu bytes. Ready. Type 'help' for console commands.\n",
                (unsigned long)getCpuFrequencyMhz(), (unsigned long)ESP.getFreeHeap());
}

void loop() {
  uint32_t now = millis();

  console::poll(now);
  battery::poll(now);
  for (Button* b : s_catchButtons) b->update(now);
  s_power.update(now);
  s_boot.update(now);

  // Any button keeps the logger on (and cancels an auto-off warning).
  bool anyDown = s_power.isDown() || s_boot.isDown();
  for (Button* b : s_catchButtons) anyDown |= b->isDown();
  if (anyDown) noteActivity(now);
  // The screen comes on as a button goes down; what the press does (a catch, say)
  // follows as it's let go, the same as with the screen on.
  s_screen.buttons(anyDown, now);

  if (s_power.takeHold()) power::off("power button");  // never returns
  if (s_boot.takeHold()) power::off("BOOT button");
  if (s_boot.takePress() | s_power.takePress()) {
    // A press that turned the screen on does only that; the next one turns the page.
    if (s_screen.pressTurnsPage()) ui::nextPage(now);
    wakeScreen(now);
  }

  // The anglers were read with the card missing; the card is back.
  home::reloadIfNeeded();
  if (anglers::reloadIfNeeded()) {
    tracklog::logAnglers(now);
    ui::anglersChanged();
  }

  record(now);
  if (gpsrx::featuresSettled()) {
    char what[96];
    gpsrx::describeFeatures(what, sizeof(what));
    Serial.printf("[gps] %s\n", what);
    tracklog::logEvent("gps_config", what, now);
  }
  storage::ensureMounted(now);  // retries every few seconds after a card error

  bletx::loop(now);
  bool phone = bletx::status().connected;
  battery::setTransfer(phone, now);
  if (phone) noteActivity(now);
  if (bletx::anglersChanged()) {
    tracklog::logAnglers(now);
    ui::anglersChanged();
  }
  if (bletx::restartDue(now)) {
    Serial.println("[main] restarting");
    ui::showNotice(bletx::fwStatus().phase == bletx::FwStatus::Installed ? "Firmware updated" : "Restarting",
                   "Back in a moment");
    lv_refr_now(nullptr);
    statusled::off();
    bletx::stop();
    trip::save();     // the trip and the gauge carry on after the restart
    battery::save();
    delay(300);
    ESP.restart();
  }
  bool updating = bletx::updating();
  if (updating) wakeScreen(now);

  ui::animate(now, !screenBlack() && !updating);
  bool slow = now - s_lastSlowUi >= UI_SLOW_REFRESH_MS || s_lastSlowUi == 0;
  if (!screenBlack() && (slow || ((s_screen.lit() || updating) && now - s_lastFastUi >= UI_FAST_REFRESH_MS))) {
    if (!ui::refreshFirmware(now)) ui::refreshLogger(now, slow);
    if (slow) s_lastSlowUi = now;
    s_lastFastUi = now;
  }

  // The clock event, power rows, and retrying rows after a card error.
  tracklog::tick(now, phone, backlight());
  checkCharging(now);
  checkAutoOff(now);
  checkLowBattery(now);
  ota::selfTest(now);

  static statusled::PhoneState s_phoneLight;
  statusled::poll(now, s_phoneLight.update(phone, bletx::status().sending || updating, now));
  updateScreen(now);
  if (!screenBlack()) lvglTask();
  delay(bletx::status().sending || updating ? 1 : LOOP_IDLE_MS);
}
