#include "power.h"

#include <Arduino.h>
#include <driver/gpio.h>
#include <driver/rtc_io.h>
#include <esp_sleep.h>

#include "battery.h"
#include "ble_transfer.h"
#include "config.h"
#include "gps.h"
#include "lvgl_port.h"
#include "screen_levels.h"
#include "st7789.h"
#include "status_led.h"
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

// Deep sleep until the power button goes low, or, if it's down right now, for
// a minute at a time until it's been let go.
[[noreturn]] static void sleepNow() {
  wakePinsAsInputs();
  delay(2);
  holdPinsForSleep();
  if (anyWakeButtonDown()) {
    esp_sleep_enable_timer_wakeup(kStuckRecheckUs);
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
  sleepNow();
}

void checkWake() {
  uint32_t start = millis();
  releaseHeldPins();
  esp_sleep_wakeup_cause_t cause = esp_sleep_get_wakeup_cause();
  if (cause != ESP_SLEEP_WAKEUP_EXT1 && cause != ESP_SLEEP_WAKEUP_TIMER) return;  // power-up or reset

  for (int i = 0; i < kWakeCount; i++) rtc_gpio_deinit((gpio_num_t)wakePin(i));  // back to plain GPIOs
  wakePinsAsInputs();
  delay(2);
  if (cause == ESP_SLEEP_WAKEUP_TIMER) sleepNow();  // the stuck-button check: still off
  if (!anyWakeButtonDown()) sleepNow();             // a knock: don't even light the screen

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
}

bool wokeByButton() { return s_wokeByButton; }

void off(const char* why) {
  Serial.printf("[power] switching off: %s\n", why);
  tracklog::logEvent("power_off", why, millis());  // written straight to the card
  battery::save();  // the gauge's learning about this pack
  trip::save();     // the trip carries on at the next switch-on
  lcdWake();
  ui::showNotice("Switching off", why);
  lcdSetBacklight(levels::bright());
  lv_refr_now(nullptr);
  statusled::off();  // it would stay lit through the sleep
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
  sleepNow();
}

}  // namespace power
