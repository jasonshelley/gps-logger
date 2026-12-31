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

float percentExact(uint16_t mv) {
  if (mv >= kCurve[0].mv) return 100;
  for (int i = 1; i < kPoints; i++) {
    if (mv >= kCurve[i].mv) {
      const Point& a = kCurve[i];      // lower
      const Point& b = kCurve[i - 1];  // higher
      float f = (float)(mv - a.mv) / (float)(b.mv - a.mv);
      return a.pct + f * (b.pct - a.pct);
    }
  }
  return 0;
}

int percentFromMv(uint16_t mv) { return (int)(percentExact(mv) + 0.5f); }

void Gauge::begin(const Stored& s) {
  m_total = s;
  m_running = false;
  m_charged = false;
  m_windowOpen = false;
  m_rawPct = -1;
}

// A charged or different pack, rather than the same one recovering at rest.
static bool freshPack(float pct, float lastPct, bool charged) {
  if (lastPct < 0) return true;
  if (pct > lastPct + kSwappedRisePct) return true;
  return pct > lastPct + kChargedRisePct && (charged || pct >= kFullPct);
}

void Gauge::onBattery(uint16_t mv, uint32_t nowMs, bool steady) {
  float pct = percentExact(mv);
  m_nowMs = nowMs;
  if (!m_running) m_rawPct = pct;
  if (!steady) {
    // The load changed: use the minute so far if there's enough of it.
    if (m_windowOpen && nowMs - m_windowStartMs >= 10000) applyReading(m_windowMax, nowMs);
    m_windowOpen = false;
    return;
  }
  if (!m_windowOpen) {
    m_windowOpen = true;
    m_windowStartMs = nowMs;
    m_windowMax = pct;
  } else if (pct > m_windowMax) {
    m_windowMax = pct;
  }
  if (nowMs - m_windowStartMs >= kWindowMs) {
    applyReading(m_windowMax, nowMs);
    m_windowOpen = false;
  }
}

void Gauge::applyReading(float pct, uint32_t nowMs) {
  if (!m_running) {
    bool fresh = freshPack(pct, m_total.lastPct, m_charged);
    if (fresh) m_total = Stored();
    m_pct = fresh || pct < m_total.lastPct ? pct : m_total.lastPct;
    m_startPct = m_pct;
    m_startMs = nowMs;
    m_running = true;
    m_charged = false;
  } else if (pct < m_pct) {
    m_pct = pct;
  }
  m_total.lastPct = m_pct;
}

void Gauge::offBattery() {
  if (m_running) m_total = snapshot();
  m_running = false;
  m_charged = true;
  m_windowOpen = false;
  m_rawPct = -1;
}

Stored Gauge::snapshot() const {
  Stored s = m_total;
  if (m_running) {
    s.dropPct += m_startPct - m_pct;
    s.hours += (float)(m_nowMs - m_startMs) / 3.6e6f;
  }
  return s;
}

Estimate Gauge::estimate() const {
  Estimate e;
  Stored s = snapshot();
  float pct = s.lastPct;
  if (!m_running && m_rawPct >= 0 && freshPack(m_rawPct, s.lastPct, m_charged)) {
    // A charged or new pack, not yet confirmed by a steady reading: its level, nothing learned.
    e.percent = (int)(m_rawPct + 0.5f);
    return e;
  }
  e.percent = pct < 0 ? 0 : (int)(pct + 0.5f);
  e.learnedHours = s.hours;
  if (s.hours < kRoughHours || s.dropPct < kRoughDropPct) return e;
  float perHour = s.dropPct / s.hours;
  e.known = true;
  e.rough = s.hours < kSureHours || s.dropPct < kSureDropPct;
  e.hoursLeft = (pct < 0 ? 0 : pct) / perHour;
  return e;
}

}  // namespace gauge
