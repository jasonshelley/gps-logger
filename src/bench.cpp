#include "bench.h"

#include <Arduino.h>
#include <HWCDC.h>
#include <driver/gpio.h>
#include <esp_sleep.h>

#include "ble_transfer.h"
#include "config.h"
#include "datalog.h"
#include "gps.h"
#include "status_led.h"
#include "ui.h"

extern "C" volatile uint32_t g_ble_rests;  // counted in the rebuilt bt.c

namespace bench {

enum Step { Normal, Dim15, Dim10, Dim5, Dim2, Card, Naps, Dark, Bluetooth, NoGps, kSteps };
static const char* const kNames[kSteps] = {
    "Normal logging, screen black", "Screen dimmed to 15%", "Screen dimmed to 10%", "Screen dimmed to 5%",
    "Screen dimmed to 2%", "Card saved every 25 s", "Processor naps", "Status light off", "Bluetooth on, resting",
    "Bluetooth on, GPS off"};
static int s_step = Normal;
static uint32_t s_since = 0, s_nappedMs = 0, s_badAtStart = 0, s_restsAtStart = 0;

static void show(const char* extra) {
  char a[24], b[112];
  snprintf(a, sizeof(a), "Test %d of %d", s_step + 1, kSteps);
  snprintf(b, sizeof(b), "%s%s%s", kNames[s_step], extra[0] ? "\n\n" : "", extra);
  ui::showNotice(a, b);
  Serial.printf("[bench] %s: %s\n", a, kNames[s_step]);
}

static void start() {
  s_since = millis();
  s_nappedMs = 0;
  s_restsAtStart = g_ble_rests;
  s_badAtStart = gpsrx::parser().failedChecksum();
}

void begin() {
  // The levels these pins have when awake must hold through a nap: the GPS's power
  // switch above all, then the screen, card, light and the buttons' pull-ups.
  static const uint8_t kPins[] = {PIN_GPS_POWER, PIN_GPS_TX, PIN_GPS_RX, PIN_LCD_BL, PIN_LCD_CS, PIN_LCD_DC,
                                  PIN_LCD_RST, PIN_SD_CS, PIN_SPI_MOSI, PIN_SPI_SCLK, PIN_SPI_MISO, PIN_RGB_LED,
                                  PIN_POWER_BUTTON, PIN_BTN_BOOT, 1, 2};
  for (uint8_t p : kPins) gpio_sleep_sel_dis((gpio_num_t)p);
  show("");
  start();
}

void next() {
  if (s_step == kSteps - 1) {  // round again, with everything as it was
    ui::showNotice("Restarting", "Back to test 1");
    statusled::off();
    delay(500);
    ESP.restart();
  }
  char extra[64] = "";
  if (s_step == Naps) {
    uint32_t ms = millis() - s_since;
    snprintf(extra, sizeof(extra), "Naps: %lu%% of the time, %lu bad GPS lines", (unsigned long)(s_nappedMs * 100ULL / (ms ? ms : 1)),
             (unsigned long)(gpsrx::parser().failedChecksum() - s_badAtStart));
  }
  if (s_step == Bluetooth)
    snprintf(extra, sizeof(extra), "The radio rested %lu times in %lu s", (unsigned long)(g_ble_rests - s_restsAtStart),
             (unsigned long)((millis() - s_since) / 1000));
  if (s_step == Dark) statusled::resume();
  s_step++;
  if (s_step == Dark) statusled::hold(statusled::Colour::Off, 0);
  if (s_step == Bluetooth) bletx::start(true);
  if (s_step == NoGps) gpsrx::powerOff();
  show(extra);
  start();
}

void stop() {
  if (s_step == Dark) statusled::resume();
  s_step = Normal;
  ui::hideNotice();
}

uint8_t dimPercent() {
  switch (s_step) {
    case Dim15: return 15;
    case Dim10: return 10;
    case Dim5: return 5;
    case Dim2: return 2;
    default: return 0;
  }
}

bool batching() { return s_step == Card; }

void idle(uint32_t nowMs, bool screenOff, bool anyDown) {
  static const uint8_t kWake[] = {PIN_BTN_BOOT, PIN_POWER_BUTTON, 1, 2};
  uint32_t ms = 0;
  if (s_step == Naps && screenOff && !anyDown && !HWCDC::isPlugged()) {
    ms = min(gpsrx::quietForMs(millis()), statusled::darkForMs(millis()));
    for (uint8_t p : kWake)
      if (digitalRead(p) == LOW) ms = 0;  // a press is on its way through the debounce
  }
  if (ms < 20) {
    delay(LOOP_IDLE_MS);
    return;
  }
  for (uint8_t p : kWake) gpio_wakeup_enable((gpio_num_t)p, GPIO_INTR_LOW_LEVEL);
  esp_sleep_enable_gpio_wakeup();
  esp_sleep_enable_timer_wakeup((uint64_t)ms * 1000);
  uint32_t t = millis();
  esp_light_sleep_start();
  s_nappedMs += millis() - t;
  for (uint8_t p : kWake) gpio_wakeup_disable((gpio_num_t)p);
  esp_sleep_disable_wakeup_source(ESP_SLEEP_WAKEUP_ALL);
}

}  // namespace bench
