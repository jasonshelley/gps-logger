#include "battest_plan.h"

namespace battest {

uint16_t pressesDue(const Plan& p, uint32_t dayMs) {
  if (!p.presses || !p.onMs) return 0;
  // Press k (from 0) is due at (2k + 1) * onMs / (2 * presses).
  uint64_t n = ((uint64_t)dayMs * 2 * p.presses / p.onMs + 1) / 2;
  return n > p.presses ? p.presses : (uint16_t)n;
}

uint32_t nextPressMs(const Plan& p, uint16_t done) {
  if (done >= p.presses || !p.presses) return UINT32_MAX;
  uint64_t at = ((uint64_t)2 * done + 1) * p.onMs / (2ULL * p.presses);
  // Round up, so pressesDue() at this time already counts it.
  if (((uint64_t)2 * done + 1) * p.onMs % (2ULL * p.presses)) at++;
  return (uint32_t)at;
}

uint32_t sleepMs(const Plan& p, uint32_t dayMs) {
  if (dayMs >= p.cycleMs || p.cycleMs - dayMs < kMinSleepMs) return kMinSleepMs;
  return p.cycleMs - dayMs;
}

float daysPerCharge(float pctUsed, float days) {
  if (pctUsed < 1 || days <= 0) return 0;
  return days * 100.0f / pctUsed;
}

}  // namespace battest
