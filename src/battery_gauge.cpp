#include "battery_gauge.h"

namespace gauge {

// Millivolts and percentage left, from the 2026-11-30 run to empty (boot 12:
// 32.7 h at about 50 mA, dim screen), with 0% at 3.30 V where that run had
// about half an hour left before the cell collapsed. Above 4.13 V is a fresh
// charge.
struct Point {
  uint16_t mv;
  uint8_t pct;
};
static const Point kCurve[] = {
    {4180, 100}, {4126, 97}, {4072, 90}, {4010, 80}, {3964, 71}, {3907, 61}, {3868, 51}, {3825, 41},
    {3783, 35},  {3737, 28}, {3680, 22}, {3612, 15}, {3543, 9},  {3493, 5},  {3397, 2},  {3300, 0},
};
static const int kPoints = sizeof(kCurve) / sizeof(kCurve[0]);

int percentFromMv(uint16_t mv) {
  if (mv >= kCurve[0].mv) return 100;
  for (int i = 1; i < kPoints; i++) {
    if (mv >= kCurve[i].mv) {
      const Point& a = kCurve[i];      // lower
      const Point& b = kCurve[i - 1];  // higher
      float f = (float)(mv - a.mv) / (float)(b.mv - a.mv);
      return (int)(a.pct + f * (b.pct - a.pct) + 0.5f);
    }
  }
  return 0;
}

void Gauge::onBattery(uint16_t mv, uint32_t nowMs) {
  int pct = percentFromMv(mv);
  if (!m_running) {
    if (m_total.lastPct >= 0 && pct > m_total.lastPct + kNewPackRisePct) m_total = Stored();
    m_running = true;
    m_startPct = pct;
    m_startMs = nowMs;
  }
  m_pct = pct;
  m_nowMs = nowMs;
  m_total.lastPct = (int8_t)pct;
}

void Gauge::offBattery() {
  if (!m_running) return;
  m_total = snapshot();
  m_running = false;
}

Stored Gauge::snapshot() const {
  Stored s = m_total;
  if (m_running) {
    s.dropPct += (float)(m_startPct - m_pct);
    s.hours += (float)(m_nowMs - m_startMs) / 3.6e6f;
  }
  return s;
}

Estimate Gauge::estimate() const {
  Estimate e;
  Stored s = snapshot();
  e.percent = s.lastPct < 0 ? 0 : s.lastPct;
  e.learnedHours = s.hours;
  if (s.hours < kRoughHours || s.dropPct < kRoughDropPct) return e;
  float perHour = s.dropPct / s.hours;
  e.known = true;
  e.rough = s.hours < kSureHours || s.dropPct < kSureDropPct;
  e.hoursLeft = (float)e.percent / perHour;
  return e;
}

}  // namespace gauge
