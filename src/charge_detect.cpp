#include "charge_detect.h"

namespace charge {

void Detector::reset() { *this = Detector(); }

uint16_t Detector::reference() const {
  uint16_t low = 0;
  for (int i = 0; i < m_refCount; i++)
    if (!low || m_ref[i] < low) low = m_ref[i];
  return low;
}

void Detector::start(uint16_t mv) {
  m_state = State::Charging;
  m_peak = m_anchor = mv;
  m_flatMin = 0;
  m_changing = false;
  m_refCount = m_refNext = 0;
}

void Detector::stop() {
  m_state = State::None;
  m_changing = false;
  m_refCount = m_refNext = 0;
}

void Detector::endMinute(uint16_t mv, bool rested) {
  if (m_state == State::None) {
    if (!rested) return;
    m_ref[m_refNext] = mv;
    m_refNext = (m_refNext + 1) % kRefMinutes;
    if (m_refCount < kRefMinutes) m_refCount++;
    return;
  }
  if (mv > m_peak) m_peak = mv;
  if (mv >= m_anchor + kStillRisingMv) {
    m_anchor = mv;
    m_flatMin = 0;
  } else if (m_flatMin < 0xFFFF) {
    m_flatMin++;
  }
  if (m_state == State::Full) return;
  if (mv >= kFullMinMv) {
    if (m_flatMin >= kFullFlatMin) m_state = State::Full;
  } else if (m_flatMin >= kStallMin) {
    stop();
  }
}

void Detector::onReading(uint16_t mv, uint32_t nowMs, bool steady, uint16_t sagMv) {
  if (steady && !m_steady) {
    m_steadySinceMs = m_minuteMs = nowMs;
    m_sum = m_n = 0;
  }
  m_steady = steady;

  // The step up or down first: it's the quick sign.
  bool changed;
  if (m_state == State::None) {
    uint16_t ref = reference();
    changed = ref && mv >= ref + kRiseMv;
  } else {
    changed = mv + kDropMv + (steady ? 0 : kLoadDropMv + sagMv) <= m_peak;
  }
  if (!changed) {
    m_changing = false;
  } else if (!m_changing) {
    m_changing = true;
    m_changeSinceMs = nowMs;
  } else if (nowMs - m_changeSinceMs >= (m_state == State::None ? kRiseHoldMs : kDropHoldMs)) {
    if (m_state == State::None) {
      start(mv);
    } else {
      stop();
      // Just off charge the voltage only settles downwards, so this will do as the
      // reference until there's a rested one: plugged in again, it's seen at once.
      if (steady) endMinute(mv, true);
    }
    m_minuteMs = nowMs;  // a minute with both in it says nothing
    m_sum = m_n = 0;
  }

  if (!steady) return;
  m_sum += mv;
  m_n++;
  if (nowMs - m_minuteMs >= 60000) {
    // Not a minute that's part way through a change.
    if (!m_changing) endMinute((uint16_t)((m_sum + m_n / 2) / m_n), m_minuteMs - m_steadySinceMs >= kRestMs);
    m_minuteMs = nowMs;
    m_sum = m_n = 0;
  }
}

}  // namespace charge
