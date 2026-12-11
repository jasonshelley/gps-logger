#include "power.h"

#include <Arduino.h>
#include <driver/gpio.h>
#include <driver/rtc_io.h>
#include <esp_sleep.h>
#include <sys/time.h>

#include "battery.h"
#include "ble_transfer.h"
#include "config.h"
#include "gps.h"
#include "lvgl_port.h"
#include "st7789.h"
#include "track_logger.h"
#include "trip_meter.h"
#include "ui.h"

#include <lvgl.h>

namespace power {

// Any button turns the logger on: the power button and the catch buttons.
static constexpr uint8_t kCatchPins[] = ANGLER_BUTTON_PINS;
static constexpr int kWakeCount = 1 + sizeof(kCatchPins) / sizeof(kCatchPins[0]);
static constexpr uint8_t wakePin(int i) { return i == 0 ? PIN_POWER_BUTTON : kCatchPins[i - 1]; }

static constexpr bool allLp(int i = 0) { return i == kWakeCount || (wakePin(i) <= 7 && allLp(i + 1)); }
static_assert(allLp(), "deep-sleep wake needs LP GPIOs (0-7) on the ESP32-C6");

// A button stuck down (squashed in a bag) would wake the chip again at once.
// While it's down, sleep on a timer instead and look again this often.
static const uint64_t kStuckRecheckUs = 60ULL * 1000 * 1000;

static bool s_wokeByButton = false;
static bool s_wokeByTimer = false;
// Set while asleep for sleepFor(), so its timer wake is told apart from the
// stuck-button check's. Kept through deep sleep in RTC memory.
static RTC_DATA_ATTR bool s_timedSleep = false;
static RTC_DATA_ATTR int64_t s_timedWakeAtUs = 0;  // on the system clock, which runs through deep sleep

static int64_t clockUs() {
  struct timeval tv;
  gettimeofday(&tv, nullptr);
  return (int64_t)tv.tv_sec * 1000000LL + tv.tv_usec;
}

// What's left of a sleepFor() a button woke the chip from too soon (a knock,
// or a stuck button), so going back to sleep keeps its wake time. 0: none.
static uint64_t timedSleepLeftUs() {
  if (!s_timedSleep) return 0;
  int64_t left = s_timedWakeAtUs - clockUs();
  return left > 1000 ? (uint64_t)left : 1000;
}

static void wakePinsAsInputs() {
  for (int i = 0; i < kWakeCount; i++) pinMode(wakePin(i), INPUT_PULLUP);
}

static bool anyWakeButtonDown() {
  for (int i = 0; i < kWakeCount; i++)
    if (digitalRead(wakePin(i)) == LOW) return true;
  return false;
}

// ---- The power-on bar: drawn straight to the panel, before LVGL is started ----
static const uint16_t kBlack = 0x0000, kTrack = 0x39E7, kGreen = 0x07E0;
static const uint16_t kBarX1 = 16, kBarX2 = LCD_WIDTH - 1 - 16, kBarY1 = 150, kBarY2 = 170;

static void fillRect(uint16_t x1, uint16_t y1, uint16_t x2, uint16_t y2, uint16_t colour) {
  static uint16_t line[LCD_WIDTH];
  for (uint16_t x = 0; x <= x2 - x1; x++) line[x] = colour;
  for (uint16_t y = y1; y <= y2; y++) lcdDrawWindow(x1, y, x2, y, line);
}

static void clearScreen() { fillRect(0, 0, LCD_WIDTH - 1, LCD_HEIGHT - 1, kBlack); }

// 0-1000: how far along the hold is.
static void drawBar(uint16_t permille) {
  uint16_t w = kBarX2 - kBarX1 + 1;
  uint16_t done = (uint32_t)w * permille / 1000;
  if (done) fillRect(kBarX1, kBarY1, kBarX1 + done - 1, kBarY2, kGreen);
  if (done < w) fillRect(kBarX1 + done, kBarY1, kBarX2, kBarY2, kTrack);
}

// Pins that must keep their level through deep sleep. The backlight pin is held
// low so the backlight can't glow from a floating pin, and the SD card's chip
// select is held high so the card stays deselected and idle. checkWake()
// releases them. (GPIO 23, the GPS switch, needs no hold: its pull-up turns
// the GPS off whenever the pin isn't driven.)
static void holdPinsForSleep() {
  pinMode(PIN_LCD_BL, OUTPUT);
  digitalWrite(PIN_LCD_BL, LOW);
  gpio_hold_en((gpio_num_t)PIN_LCD_BL);
  pinMode(PIN_SD_CS, OUTPUT);
  digitalWrite(PIN_SD_CS, HIGH);
  gpio_hold_en((gpio_num_t)PIN_SD_CS);
}

static void releaseHeldPins() {
  gpio_hold_dis((gpio_num_t)PIN_LCD_BL);
  gpio_hold_dis((gpio_num_t)PIN_SD_CS);
}

// Deep sleep until a button goes low, or, if one is down right now, for a
// minute at a time until it's been let go. With timerUs, also wakes after that
// long (sleepFor()); then a button stuck down only stops the buttons waking it.
[[noreturn]] static void sleepNow(uint64_t timerUs = 0) {
  wakePinsAsInputs();
  delay(2);
  holdPinsForSleep();
  s_timedSleep = timerUs != 0;
  if (timerUs) {
    s_timedWakeAtUs = clockUs() + (int64_t)timerUs;
    esp_sleep_enable_timer_wakeup(timerUs);
  }
  if (anyWakeButtonDown()) {
    if (!timerUs) esp_sleep_enable_timer_wakeup(kStuckRecheckUs);
  } else {
    // The buttons' pull-ups have to stay on in deep sleep, so they're set on the LP pins.
    uint64_t mask = 0;
    for (int i = 0; i < kWakeCount; i++) {
      gpio_num_t pin = (gpio_num_t)wakePin(i);
      rtc_gpio_pullup_en(pin);
      rtc_gpio_pulldown_dis(pin);
      mask |= 1ULL << wakePin(i);
    }
#if SOC_PM_SUPPORT_RTC_PERIPH_PD
    esp_sleep_pd_config(ESP_PD_DOMAIN_RTC_PERIPH, ESP_PD_OPTION_ON);
#endif
    esp_sleep_enable_ext1_wakeup_io(mask, ESP_EXT1_WAKEUP_ANY_LOW);
  }
  Serial.flush();
  esp_deep_sleep_start();
}

// The screen was lit for the power-on bar, and the button was let go too soon.
[[noreturn]] static void backToSleep() {
  lcdSetBacklight(0);
  clearScreen();
  ledcDetach(PIN_LCD_BL);  // so the pin can be held low through the sleep
  lcdSleep();
  sleepNow(timedSleepLeftUs());
}

void checkWake() {
  uint32_t start = millis();
  releaseHeldPins();
  esp_sleep_wakeup_cause_t cause = esp_sleep_get_wakeup_cause();
  if (cause != ESP_SLEEP_WAKEUP_EXT1 && cause != ESP_SLEEP_WAKEUP_TIMER) return;  // power-up or reset
  if (cause == ESP_SLEEP_WAKEUP_TIMER && s_timedSleep) {  // sleepFor() is over: start as usual
    s_timedSleep = false;
    s_wokeByTimer = true;
    for (int i = 0; i < kWakeCount; i++) rtc_gpio_deinit((gpio_num_t)wakePin(i));
    return;
  }

  for (int i = 0; i < kWakeCount; i++) rtc_gpio_deinit((gpio_num_t)wakePin(i));  // back to plain GPIOs
  wakePinsAsInputs();
  delay(2);
  if (cause == ESP_SLEEP_WAKEUP_TIMER) sleepNow(timedSleepLeftUs());  // the stuck-button check: still off
  if (!anyWakeButtonDown()) sleepNow(timedSleepLeftUs());             // a knock: don't even light the screen

  // Woken by a button: light the screen with a bar that fills while it's held.
  // On only if it stays down POWER_ON_HOLD_MS.
  lcdInit();
  clearScreen();
  for (;;) {
    uint32_t held = millis() - start;
    if (!anyWakeButtonDown()) backToSleep();
    if (held >= POWER_ON_HOLD_MS) break;
    drawBar(held * 1000 / POWER_ON_HOLD_MS);
    delay(20);
  }
  drawBar(1000);  // stays up until the logger screen is drawn
  s_wokeByButton = true;
  s_timedSleep = false;
}

bool wokeByButton() { return s_wokeByButton; }
bool wokeByTimer() { return s_wokeByTimer; }

[[noreturn]] static void switchOff(const char* why, uint64_t timerUs) {
  Serial.printf("[power] switching off: %s\n", why);
  tracklog::logEvent("power_off", why, millis());  // written straight to the card
  battery::save();  // the gauge's learning about this pack
  trip::save();     // the trip carries on at the next switch-on
  ui::showNotice("Switching off", why);
  lcdSetBacklight(BACKLIGHT_BRIGHT_PERCENT);
  lv_refr_now(nullptr);
  bletx::stop();
  gpsrx::powerOff();
  delay(1500);  // long enough to read

  // Let go of the buttons first, or they wake the chip straight away. A button
  // still down after this is handled by sleepNow()'s stuck-button check.
  wakePinsAsInputs();
  uint32_t start = millis();
  while (anyWakeButtonDown() && millis() - start < 5000) delay(10);

  lcdSetBacklight(0);
  clearScreen();  // so the next power-on doesn't flash this screen
  ledcDetach(PIN_LCD_BL);  // so the pin can be held low through the sleep
  lcdSleep();
  sleepNow(timerUs);
}

void off(const char* why) { switchOff(why, 0); }

void sleepFor(uint32_t ms, const char* why) { switchOff(why, (uint64_t)(ms ? ms : 1) * 1000ULL); }

}  // namespace power
