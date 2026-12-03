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
#include "st7789.h"
#include "track_logger.h"
#include "trip_meter.h"
#include "ui.h"

#include <lvgl.h>

namespace power {

static_assert(PIN_POWER_BUTTON <= 7, "deep-sleep wake needs an LP GPIO (0-7) on the ESP32-C6");

// A button stuck down (squashed in a bag) would wake the chip again at once.
// While it's down, sleep on a timer instead and look again this often.
static const uint64_t kStuckRecheckUs = 60ULL * 1000 * 1000;

static bool s_wokeByButton = false;

static bool buttonDown() { return digitalRead(PIN_POWER_BUTTON) == LOW; }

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
  pinMode(PIN_POWER_BUTTON, INPUT_PULLUP);
  delay(2);
  holdPinsForSleep();
  if (buttonDown()) {
    esp_sleep_enable_timer_wakeup(kStuckRecheckUs);
  } else {
    // The button's pull-up has to stay on in deep sleep, so it's set on the LP pin.
    rtc_gpio_pullup_en((gpio_num_t)PIN_POWER_BUTTON);
    rtc_gpio_pulldown_dis((gpio_num_t)PIN_POWER_BUTTON);
#if SOC_PM_SUPPORT_RTC_PERIPH_PD
    esp_sleep_pd_config(ESP_PD_DOMAIN_RTC_PERIPH, ESP_PD_OPTION_ON);
#endif
    esp_sleep_enable_ext1_wakeup_io(1ULL << PIN_POWER_BUTTON, ESP_EXT1_WAKEUP_ANY_LOW);
  }
  Serial.flush();
  esp_deep_sleep_start();
}

void checkWake() {
  releaseHeldPins();
  esp_sleep_wakeup_cause_t cause = esp_sleep_get_wakeup_cause();
  if (cause != ESP_SLEEP_WAKEUP_EXT1 && cause != ESP_SLEEP_WAKEUP_TIMER) return;  // power-up or reset

  rtc_gpio_deinit((gpio_num_t)PIN_POWER_BUTTON);  // back to a plain GPIO
  pinMode(PIN_POWER_BUTTON, INPUT_PULLUP);
  delay(2);
  if (cause == ESP_SLEEP_WAKEUP_TIMER) sleepNow();  // the stuck-button check: still off

  // Woken by the button: on only if it stays down.
  uint32_t start = millis();
  while (millis() - start < POWER_ON_HOLD_MS) {
    if (!buttonDown()) sleepNow();
    delay(10);
  }
  s_wokeByButton = true;
}

bool wokeByButton() { return s_wokeByButton; }

void off(const char* why) {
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

  // Let go of the button first, or it wakes the chip straight away. A button
  // still down after this is handled by sleepNow()'s stuck-button check.
  pinMode(PIN_POWER_BUTTON, INPUT_PULLUP);
  uint32_t start = millis();
  while (buttonDown() && millis() - start < 5000) delay(10);

  lcdSetBacklight(0);
  ledcDetach(PIN_LCD_BL);  // so the pin can be held low through the sleep
  lcdSleep();
  sleepNow();
}

}  // namespace power
