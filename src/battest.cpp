#include "battest.h"

#include <Arduino.h>
#include <Preferences.h>
#include <SD.h>

#include "battery.h"
#include "battest_plan.h"
#include "clock.h"
#include "config.h"
#include "power.h"
#include "storage.h"
#include "track_logger.h"
#include "ui.h"

namespace battest {

static const char* kNvs = "battest";
static const char* kCsv = "/battest.csv";
static const uint8_t kVersion = 1;

enum Phase : uint8_t { Logging, Sync, Asleep };

// Kept in NVS as one blob.
struct State {
  uint8_t version;
  bool on;
  uint8_t phase;
  uint8_t stopPct;
  Plan plan;
  uint16_t day;          // 1, 2, ...
  uint16_t pressed;      // today's simulated presses so far
  uint32_t dayMs;        // time awake today, as of the last save
  uint32_t awakeMs;      // time awake on all days before today
  uint8_t startPct;      // the gauge when the test started
  uint16_t startMv;
  uint8_t dayStartPct;   // ... and when today started
  uint16_t dayStartMv;
  uint32_t startUtc;     // 0 if the clock wasn't set
};

static State s;
static uint32_t s_bootMs = 0;       // this start's millis() that s.dayMs counts from
static uint32_t s_lastSaveMs = 0;
static uint32_t s_lastCheckRowMs = 0;
static uint32_t s_lastPollMs = 0;
static uint32_t s_syncStartMs = 0;  // this start's Sync phase began
static bool s_syncSawTransfer = false;
static uint32_t s_noticeUntil = 0;

static const uint32_t kSaveEveryMs = 5UL * 60 * 1000;
static const uint32_t kCheckRowEveryMs = 15UL * 60 * 1000;
static const uint32_t kSyncMaxMs = 30UL * 60 * 1000;      // a sync window never lasts longer
static const uint32_t kStopSettleMs = 2UL * 60 * 1000;    // gauge settles before the 50% check
static const uint32_t kNoticeMs = 10000;

static uint32_t dayMs(uint32_t nowMs) { return s.dayMs + (nowMs - s_bootMs); }

static void save(uint32_t nowMs) {
  State w = s;
  w.dayMs = dayMs(nowMs);
  Preferences p;
  if (p.begin(kNvs, false)) {
    p.putBytes("s", &w, sizeof(w));
    p.end();
  }
  s_lastSaveMs = nowMs;
}

static bool load() {
  Preferences p;
  if (!p.begin(kNvs, true)) return false;
  State r{};
  size_t n = p.getBytes("s", &r, sizeof(r));
  p.end();
  if (n != sizeof(r) || r.version != kVersion) return false;
  s = r;
  return true;
}

static const char* sourceName() {
  switch (battery::source()) {
    case battery::Source::Battery: return "battery";
    case battery::Source::External: return "external";
    default: return "unknown";
  }
}

// A row in /battest.csv and an event in the events stream (which the app syncs).
// time_utc,uptime_s,day,event,battery_mv,percent,day_min,presses_today,awake_h_total,source,detail
static void logRow(const char* event, const char* detail, uint32_t nowMs) {
  uint16_t mv = battery::millivolts();
  int pct = battery::level().percent;
  uint32_t dm = dayMs(nowMs);
  float awakeH = (s.awakeMs + dm) / 3600000.0f;
  char iso[24] = "";
  if (clk::isSet()) clk::formatIsoUtc(clk::now(), iso, sizeof(iso));
  Serial.printf("[battest] day %u %s %u mV %d%% (%lu min into the day, %u presses) %s\n", s.day, event, mv, pct,
                (unsigned long)(dm / 60000), s.pressed, detail);

  char ev[72];
  snprintf(ev, sizeof(ev), "%s day %u %u mV %d%%%s%s", event, s.day, mv, pct, *detail ? " " : "", detail);
  tracklog::logEvent("battest", ev, nowMs);

  if (!storage::mounted()) return;
  bool fresh = !SD.exists(kCsv);
  File f = SD.open(kCsv, FILE_APPEND);
  if (!f) {
    storage::markFailed();
    return;
  }
  if (fresh) f.println("time_utc,uptime_s,day,event,battery_mv,percent,day_min,presses_today,awake_h_total,source,detail");
  f.printf("%s,%lu,%u,%s,%u,%d,%lu,%u,%.2f,%s,%s\n", iso, (unsigned long)(nowMs / 1000), s.day, event, mv, pct,
           (unsigned long)(dm / 60000), s.pressed, awakeH, sourceName(), detail);
  f.close();
}

static void showNotice(const char* line1, const char* line2, uint32_t nowMs) {
  ui::showNotice(line1, line2);
  s_noticeUntil = (nowMs + kNoticeMs) | 1;
}

static void startDay(const char* how, uint32_t nowMs) {
  s.awakeMs += s.dayMs;
  s.day++;
  s.dayMs = 0;
  s_bootMs = nowMs;
  s.pressed = 0;
  s.phase = Logging;
  s.dayStartMv = battery::millivolts();
  s.dayStartPct = (uint8_t)battery::level().percent;
  save(nowMs);
  logRow("day_start", how, nowMs);
  char line[40];
  snprintf(line, sizeof(line), "Battery test: day %u", s.day);
  showNotice(line, "Logging, then sync, then sleep", nowMs);
}

void begin(uint32_t nowMs) {
  s_bootMs = nowMs;
  if (!load() || !s.on) {
    s.on = false;
    return;
  }
  if (s.phase == Asleep) {
    startDay(power::wokeByTimer() ? "woken by timer" : power::wokeByButton() ? "woken by button" : "started", nowMs);
  } else {
    // A reset, a crash or a switch-off part way through the day: carry on with it.
    logRow("resume", s.phase == Sync ? "in sync" : "logging", nowMs);
  }
  s_lastCheckRowMs = nowMs;
}

bool active() { return s.on; }

bool start(float onHours, uint16_t presses, float cycleHours, uint8_t stopPercent, uint32_t nowMs) {
  if (s.on) return false;
  if (!(onHours > 0) || !(cycleHours > onHours) || cycleHours > 24 * 7 || presses > 1000 || stopPercent > 95)
    return false;
  s = State{};
  s.version = kVersion;
  s.on = true;
  s.stopPct = stopPercent;
  s.plan.onMs = (uint32_t)(onHours * 3600000.0f);
  s.plan.cycleMs = (uint32_t)(cycleHours * 3600000.0f);
  s.plan.presses = presses;
  s.startMv = battery::millivolts();
  s.startPct = (uint8_t)battery::level().percent;
  s.startUtc = clk::isSet() ? (uint32_t)clk::now() : 0;
  char detail[64];
  snprintf(detail, sizeof(detail), "on %.2f h presses %u cycle %.2f h stop %u%%", onHours, presses, cycleHours,
           stopPercent);
  logRow("test_start", detail, nowMs);
  startDay("test start", nowMs);
  return true;
}

void stop(const char* why, uint32_t nowMs) {
  if (!s.on) return;
  logRow("test_stop", why, nowMs);
  s.on = false;
  save(nowMs);
}

// The day's work is done: sleep until the next day starts.
[[noreturn]] static void sleepUntilNextDay(uint32_t nowMs) {
  uint32_t dm = dayMs(nowMs);
  uint32_t ms = sleepMs(s.plan, dm);
  char detail[40];
  snprintf(detail, sizeof(detail), "sleeping %lu min", (unsigned long)(ms / 60000));
  logRow("sleep", detail, nowMs);
  s.phase = Asleep;
  save(nowMs);
  char why[48];
  snprintf(why, sizeof(why), "battery test day %u done", s.day);
  power::sleepFor(ms, why);
}

[[noreturn]] static void finish(uint32_t nowMs) {
  int pct = battery::level().percent;
  char detail[48];
  snprintf(detail, sizeof(detail), "reached %d%% (stop at %u%%)", pct, s.stopPct);
  logRow("test_done", detail, nowMs);
  s.on = false;
  save(nowMs);
  char why[40];
  snprintf(why, sizeof(why), "battery test done at %d%%", pct);
  power::off(why);
}

Action poll(uint32_t nowMs, bool transferMode, bool phoneConnected) {
  if (!s.on) return Action::None;
  if (s_noticeUntil && (int32_t)(nowMs - s_noticeUntil) >= 0) {
    s_noticeUntil = 0;
    ui::hideNotice();
  }
  if (nowMs - s_lastPollMs < 1000) return Action::None;
  s_lastPollMs = nowMs;

  uint32_t dm = dayMs(nowMs);
  if (nowMs - s_lastSaveMs >= kSaveEveryMs) save(nowMs);
  if (nowMs - s_lastCheckRowMs >= kCheckRowEveryMs) {
    s_lastCheckRowMs = nowMs;
    logRow("check", transferMode ? "transfer" : "logging", nowMs);
  }

  // The end of the test: the gauge at the stop level, on battery, once it's settled.
  battery::Level lv = battery::level();
  if (battery::source() == battery::Source::Battery && battery::millivolts() > 0 &&
      nowMs - s_bootMs >= kStopSettleMs && lv.percent <= s.stopPct)
    finish(nowMs);

  if (s.phase == Logging) {
    if (pressesDue(s.plan, dm) > s.pressed) {
      s.pressed++;
      logRow("press", "", nowMs);
      return Action::Press;
    }
    if (dm >= s.plan.onMs) {
      s.phase = Sync;
      s_syncStartMs = nowMs;
      s_syncSawTransfer = transferMode;
      save(nowMs);
      logRow("sync_start", "", nowMs);
      return transferMode ? Action::None : Action::StartSync;
    }
    return Action::None;
  }

  // Sync: Bluetooth on until the phone has synced and gone (Transfer mode goes
  // back to Logging after TRANSFER_IDLE_MS with no phone), at most kSyncMaxMs.
  if (!s_syncStartMs) {  // started part way through the sync window
    s_syncStartMs = nowMs;
    s_syncSawTransfer = transferMode;
    if (!transferMode) return Action::StartSync;
  }
  if (transferMode) s_syncSawTransfer = true;
  bool backToLogging = s_syncSawTransfer && !transferMode;
  bool tooLong = nowMs - s_syncStartMs >= kSyncMaxMs && !phoneConnected;
  if (backToLogging || tooLong) {
    logRow("sync_end", backToLogging ? "phone gone" : "time limit", nowMs);
    sleepUntilNextDay(nowMs);
  }
  return Action::None;
}

void printStatus(uint32_t nowMs) {
  if (!s.on) {
    Serial.println("Battery test: not running. 'battest start [on_hours] [presses] [cycle_hours] [stop_percent]'");
    Serial.printf("  defaults: %.1f h on, %u presses, %.1f h cycle, stop at %u%%. Results: %s\n",
                  BATTEST_ON_HOURS, BATTEST_PRESSES, BATTEST_CYCLE_HOURS, BATTEST_STOP_PERCENT, kCsv);
    return;
  }
  uint32_t dm = dayMs(nowMs);
  const char* phase = s.phase == Logging ? "logging" : s.phase == Sync ? "sync" : "asleep";
  Serial.printf("Battery test: day %u, %s, %lu of %lu min, %u of %u presses\n", s.day, phase,
                (unsigned long)(dm / 60000), (unsigned long)(s.plan.onMs / 60000), s.pressed, s.plan.presses);
  int pct = battery::level().percent;
  Serial.printf("  battery %u mV %d%% (%s); test started at %u mV %u%%, today at %u mV %u%%; stops at %u%%\n",
                battery::millivolts(), pct, sourceName(), s.startMv, s.startPct, s.dayStartMv, s.dayStartPct,
                s.stopPct);
  float days = (s.day - 1) + (float)dm / s.plan.cycleMs;
  float used = (float)s.startPct - pct;
  float perCharge = daysPerCharge(used, days);
  if (perCharge > 0) Serial.printf("  so far: %.0f%% used in %.1f days, about %.1f days per charge\n", used, days, perCharge);
  if (battery::source() != battery::Source::Battery)
    Serial.println("  Not on battery: unplug USB, or the battery isn't being drained");
  Serial.printf("  Results: %s (cat battest.csv)\n", kCsv);
}

}  // namespace battest
