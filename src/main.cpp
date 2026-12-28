// ESP32-C6 fishing GPS logger.
// Requirements: docs/requirements.md. Pins and constants: include/config.h.

#include <Arduino.h>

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

// BOOT: press for Details and back to Catches, hold to switch between Logging and Transfer.
// (It's inside the box once that's built; the power button does the press too.)
static Button s_boot(PIN_BTN_BOOT, BUTTON_DEBOUNCE_MS, BUTTON_HOLD_MS);
// Power button: press for the next page (like BOOT), hold to switch off.
static Button s_power(PIN_POWER_BUTTON, BUTTON_DEBOUNCE_MS, POWER_OFF_HOLD_MS);
static Mode s_mode = Mode::Logging;
static uint32_t s_transferActiveAt = 0;  // entering Transfer, or the phone last connected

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

static void enterMode(Mode m, const char* why) {
  if (m == s_mode) return;
  s_mode = m;
  battery::setTransfer(m == Mode::Transfer, millis());
  Serial.printf("[mode] %s (%s)\n", modeName(m), why);
  tracklog::logMode(m == Mode::Transfer, millis());  // entering Transfer ends the trip
  if (m == Mode::Transfer) {
    bletx::start();
    s_transferActiveAt = millis();
  } else {
    bletx::stop();
  }
  ui::showMode(m);
  s_lastSlowUi = s_lastFastUi = 0;  // redraw straight away
  wakeScreen(millis());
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

void setup() {
  // Switched off and woken by a knock on the power button: back to sleep before
  // starting anything.
  power::checkWake();
  // New firmware from an update counts its starts here, before anything that could crash.
  ota::bootCheck();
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
  tracklog::begin(s_mode == Mode::Transfer ? "transfer" : "logging");  // the boot event; starts the trip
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
  ui::begin(s_mode);
  gpsrx::begin();

  Serial.printf("[mode] %s at boot\n", modeName(s_mode));
  if (s_mode == Mode::Transfer) {
    battery::setTransfer(true, millis());
    bletx::start();
    s_transferActiveAt = millis();
  }
  wakeScreen(millis());
  noteActivity(millis());
  Serial.printf("CPU %lu MHz. Ready. Type 'help' for console commands.\n", (unsigned long)getCpuFrequencyMhz());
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
  if (s_boot.takeHold())
    enterMode(s_mode == Mode::Logging ? Mode::Transfer : Mode::Logging, "BOOT held");
  if (s_boot.takePress() | s_power.takePress()) {
    // A press that turned the screen on does only that; the next one turns the page.
    if (s_screen.pressTurnsPage() && s_mode == Mode::Logging) ui::nextPage(now);
    wakeScreen(now);
  }

  // The anglers were read with the card missing; the card is back.
  home::reloadIfNeeded();
  if (anglers::reloadIfNeeded()) {
    tracklog::logAnglers(now);
    ui::anglersChanged();
  }

  // GPS is parsed in both modes so the clock stays right, but only Logging mode logs.
  bool newLocation = gpsrx::poll(now);
  if (gpsrx::featuresSettled()) {
    char what[96];
    gpsrx::describeFeatures(what, sizeof(what));
    Serial.printf("[gps] %s\n", what);
    tracklog::logEvent("gps_config", what, now);
  }
  storage::ensureMounted(now);  // retries every few seconds after a card error

  bool fastLoop = false;
  if (s_mode == Mode::Logging) {
    if (newLocation) {
      GoodFix fix;
      if (gpsrx::currentFix(fix, now)) tracklog::onLocation(fix, now);
    }
    for (int i = 0; i < kButtons; i++) handleCatchButton(i, now);
    ui::animate(now, !s_screen.off());

    bool slow = now - s_lastSlowUi >= UI_SLOW_REFRESH_MS || s_lastSlowUi == 0;
    if (!screenBlack() && (slow || (s_screen.lit() && now - s_lastFastUi >= UI_FAST_REFRESH_MS))) {
      ui::refreshLogger(now, slow);
      if (slow) s_lastSlowUi = now;
      s_lastFastUi = now;
    }
  } else {
    // Presses in Transfer mode are ignored (logging is off).
    bool any = false;
    for (Button* b : s_catchButtons) any |= b->takePress() | b->takeHold();
    if (any) {
      Serial.println("[btn] ignored in Transfer mode");
      wakeScreen(now);
    }
    bletx::loop(now);
    if (bletx::anglersChanged()) {
      tracklog::logAnglers(now);
      ui::anglersChanged();
    }
    fastLoop = bletx::status().sending || bletx::updating();
    if (bletx::restartDue(now)) {
      Serial.println("[ota] restarting into the new firmware");
      ui::showNotice("Firmware updated", "Restarting");
      lv_refr_now(nullptr);
      statusled::off();
      bletx::stop();
      delay(300);
      ESP.restart();
    }
    if (bletx::status().connected) {
      wakeScreen(now);  // stay readable while the phone is talking to us
      noteActivity(now);
      s_transferActiveAt = now;
    }
    // Signed: s_transferActiveAt can be a millisecond after 'now' when enterMode() set it this pass.
    if ((int32_t)(now - s_transferActiveAt) >= (int32_t)TRANSFER_IDLE_MS)
      enterMode(Mode::Logging, "no phone for 10 min");
    if (!screenBlack() && (now - s_lastFastUi >= UI_FAST_REFRESH_MS || s_lastFastUi == 0)) {
      ui::refreshTransfer(now);
      s_lastFastUi = now;
    }
  }

  // Both modes: the clock event, power rows, and retrying rows after a card error.
  tracklog::tick(now, s_mode == Mode::Transfer, backlight());
  checkCharging(now);
  checkAutoOff(now);
  checkLowBattery(now);
  ota::selfTest(now);

  statusled::poll(now, s_mode == Mode::Logging      ? statusled::Phone::None
                       : bletx::status().connected ? statusled::Phone::Connected
                                                   : statusled::Phone::Waiting);
  updateScreen(now);
  if (!screenBlack()) lvglTask();
  delay(fastLoop ? 1 : LOOP_IDLE_MS);
}
