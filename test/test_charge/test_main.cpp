// Native unit tests for telling a charge from the voltage (src/charge_detect.cpp).
//   pio test -e native -f test_charge
//
// The readings come from a simple model of the pack: the gauge's discharge
// curve, a resistance that acts at once and two that build up over minutes
// (what makes a cell recover slowly after a load), and a TP4056: 1 A until it
// reads 4.2 V at its terminals, then held there until the current falls to 0.1 A.

#include <math.h>
#include <unity.h>

#include <initializer_list>

#include "battery_gauge.h"
#include "charge_detect.h"

using charge::State;

void setUp() {}
void tearDown() {}

static float ocv(float pct) {
  if (pct >= 100) return 4180 + (pct - 100) * 10;
  for (int mv = 4180; mv >= 3300; mv--)
    if (gauge::percentExact(mv) <= pct) return mv;
  return 3300;
}

struct Pack {
  float capacityAh = 7.0f;
  float ohms = 0.05f;             // cells and wiring, at once
  float slow1 = 0.02f, slow2 = 0.02f;  // built up over 1 and 15 minutes
  float pct = 60;
  float chargerA = 0;  // 0: not plugged in
  bool chargerDone = false;
  float drift = 0;     // mV added to the reading (the logger warming up)

  float v1 = 0, v2 = 0;
  uint32_t seed = 1;
  float mv = 0;  // smoothed as in battery.cpp
  float cellA = 0;

  // One second at this load; returns the logger's smoothed reading.
  uint16_t second(float loadA) {
    float rest = ocv(pct) + v1 + v2;
    float in = -loadA;
    if (chargerA > 0) {
      if (chargerDone && rest < 4050) chargerDone = false;
      if (!chargerDone) {
        in = chargerA - loadA;
        float limit = (4200 - rest) / 1000 / ohms;
        if (in > limit) in = limit;
        if (in + loadA < 0.1f) {
          chargerDone = true;
          in = -loadA;
        }
      }
    }
    cellA = in;
    pct += in / capacityAh / 3600 * 100;
    v1 += (in * slow1 * 1000 - v1) / 60;
    v2 += (in * slow2 * 1000 - v2) / 900;
    seed = seed * 1103515245u + 12345u;
    float noise = (float)((seed >> 16) % 9) - 4;
    float raw = rest + in * ohms * 1000 + noise + drift;
    mv = mv == 0 || fabsf(raw - mv) > 300 ? raw : (mv * 3 + raw) / 4;
    return (uint16_t)(mv + 0.5f);
  }
};

struct Rig {
  Pack pack;
  charge::Detector d;
  uint32_t t = 0;          // seconds
  uint32_t loadSince = 0;
  int load = 1;            // 0 dim, 1 bright, 2 Transfer: starts bright
  uint32_t brightFor = 30, brightEvery = 0;  // presses
  int entered[3] = {0, 0, 0};

  void setLoad(int l) {
    if (l != load) loadSince = t;
    load = l;
  }
  void step() {
    static const float kAmps[3] = {0.050f, 0.135f, 0.150f};
    uint16_t mv = pack.second(kAmps[load]);
    State before = d.state();
    d.onReading(mv, t * 1000, load == 0 && t - loadSince >= 30, 0);
    if (d.state() != before) entered[(int)d.state()]++;
    t++;
  }
  // Dim but for the presses.
  void run(uint32_t seconds) {
    for (uint32_t i = 0; i < seconds; i++) {
      setLoad(t < 30 || (brightEvery && t % brightEvery < brightFor) ? 1 : 0);
      step();
    }
  }
  void transfer(uint32_t seconds) {
    for (uint32_t i = 0; i < seconds; i++) {
      setLoad(2);
      step();
    }
  }
  // Seconds until the state, or -1.
  int until(State s, uint32_t limit) {
    for (uint32_t i = 0; i < limit; i++) {
      if (d.state() == s) return (int)i;
      run(1);
    }
    return -1;
  }
};

static void weak(Pack& p) {
  // Worn cells and thin wire.
  p.capacityAh = 1.6f;
  p.ohms = 0.25f;
  p.slow1 = 0.1f;
  p.slow2 = 0.1f;
}

// A day's use with presses and syncs: the bounce when the screen dims or
// Transfer mode ends is never a charge.
static void test_recovery_is_not_a_charge() {
  for (int w = 0; w < 2; w++) {
    for (uint32_t every : {0u, 240u, 1200u}) {
      Rig r;
      if (w) weak(r.pack);
      r.pack.pct = 95;
      r.brightEvery = every;
      for (int h = 0; h < 20; h++) {
        r.run(3000);
        r.transfer(600);
      }
      TEST_ASSERT_EQUAL_INT(0, r.entered[(int)State::Charging]);
      TEST_ASSERT_EQUAL_INT(0, r.entered[(int)State::Full]);
    }
  }
}

// Straight after a long Transfer, with no reading from before it.
static void test_switched_on_into_transfer() {
  Rig r;
  weak(r.pack);
  r.transfer(1800);
  r.run(2 * 3600);
  TEST_ASSERT_EQUAL_INT(0, r.entered[(int)State::Charging]);
}

static void test_full_pack_at_rest_claims_nothing() {
  Rig r;
  r.pack.pct = 100;
  r.run(6 * 3600);
  TEST_ASSERT_EQUAL_INT(0, r.entered[(int)State::Charging] + r.entered[(int)State::Full]);
}

// The reading creeping up 15 mV as the box warms in the sun.
static void test_warming_up_is_not_a_charge() {
  Rig r;
  for (int i = 0; i < 180; i++) {
    r.run(60);
    if (i >= 60 && i < 120) r.pack.drift += 0.25f;
  }
  TEST_ASSERT_EQUAL_INT(0, r.entered[(int)State::Charging]);
}

static void test_plug_in_and_out() {
  for (float pct : {15.0f, 45.0f, 75.0f}) {
    Rig r;
    r.pack.pct = pct;
    r.run(1200);
    r.pack.chargerA = 1;
    int took = r.until(State::Charging, 3600);
    TEST_ASSERT_TRUE(took >= 0 && took <= 90);
    r.brightEvery = 600;
    r.run(3600);
    TEST_ASSERT_EQUAL_INT((int)State::Charging, (int)r.d.state());
    TEST_ASSERT_EQUAL_INT(1, r.entered[(int)State::Charging]);
    r.brightEvery = 0;
    r.pack.chargerA = 0;
    took = r.until(State::None, 3600);
    TEST_ASSERT_TRUE(took >= 0 && took <= 60);
    // And straight back in again.
    r.run(60);
    r.pack.chargerA = 1;
    took = r.until(State::Charging, 3600);
    TEST_ASSERT_TRUE(took >= 0 && took <= 90);
  }
}

// Plugged in with the screen bright: the rise is seen without waiting for it to dim.
static void test_plug_in_while_bright_and_in_transfer() {
  Rig r;
  r.run(1200);
  r.pack.chargerA = 1;
  r.transfer(180);
  TEST_ASSERT_EQUAL_INT((int)State::Charging, (int)r.d.state());
  r.run(1800);
  TEST_ASSERT_EQUAL_INT(1, r.entered[(int)State::Charging]);
}

// Charging all the way: one spell of charging, then full, and nearly full when it says so.
static void test_charges_to_full() {
  for (uint32_t every : {0u, 1200u}) {
    Rig r;
    r.pack.pct = 20;
    r.run(1200);
    r.brightEvery = every;
    r.pack.chargerA = 1;
    TEST_ASSERT_TRUE(r.until(State::Charging, 600) >= 0);
    int took = r.until(State::Full, 14 * 3600);
    TEST_ASSERT_TRUE(took > 4 * 3600);
    TEST_ASSERT_TRUE(r.pack.pct >= 95);
    TEST_ASSERT_EQUAL_INT(1, r.entered[(int)State::Charging]);
    TEST_ASSERT_EQUAL_INT(0, r.entered[(int)State::None]);
  }
}

// The current already tapering when it comes off: a smaller step down.
static void test_unplugged_near_full() {
  Rig r;
  r.pack.pct = 80;
  r.run(1200);
  r.pack.chargerA = 1;
  while (r.pack.chargerA > 0) {
    r.run(1);
    if (r.pack.mv > 4150 && r.pack.cellA < 0.4f && r.pack.cellA > 0) r.pack.chargerA = 0;
  }
  int took = r.until(State::None, 3 * 3600);
  TEST_ASSERT_TRUE(took >= 0 && took <= 1800);
}

// Switched on when it's already charging: no step to see, only the climb.
static void test_switched_on_while_charging() {
  for (float pct : {15.0f, 45.0f, 75.0f}) {
    Rig r;
    r.pack.pct = pct;
    r.pack.chargerA = 1;
    r.pack.v1 = 20;
    r.pack.v2 = 20;
    int took = r.until(State::Charging, 3 * 3600);
    TEST_ASSERT_TRUE(took >= 0 && took <= 45 * 60);
  }
}

static void test_other_supply_forgets() {
  Rig r;
  r.run(1200);
  r.pack.chargerA = 1;
  r.run(300);
  TEST_ASSERT_EQUAL_INT((int)State::Charging, (int)r.d.state());
  r.d.reset();
  TEST_ASSERT_EQUAL_INT((int)State::None, (int)r.d.state());
}

int main() {
  UNITY_BEGIN();
  RUN_TEST(test_recovery_is_not_a_charge);
  RUN_TEST(test_switched_on_into_transfer);
  RUN_TEST(test_full_pack_at_rest_claims_nothing);
  RUN_TEST(test_warming_up_is_not_a_charge);
  RUN_TEST(test_plug_in_and_out);
  RUN_TEST(test_plug_in_while_bright_and_in_transfer);
  RUN_TEST(test_charges_to_full);
  RUN_TEST(test_unplugged_near_full);
  RUN_TEST(test_switched_on_while_charging);
  RUN_TEST(test_other_supply_forgets);
  return UNITY_END();
}
