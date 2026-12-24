// Native unit tests for the GPS module's settings (src/ubx.cpp, src/gps_config.cpp),
// against a pretend u-blox 7.
//   pio test -e native -f test_gps_config

#include <string.h>
#include <unity.h>

#include <string>
#include <vector>

#include "gps_config.h"
#include "ubx.h"

using gpscfg::Configurator;
using gpscfg::State;

// ---- A pretend GPS: settings by message id, answers queued for the logger ----

struct FakeGps {
  bool alive = true;
  int refuseWrite = -1;    // NAK writes to this id
  int ignoreWrite = -1;    // ACK writes to this id but don't change anything
  int dropCommands = 0;    // lose this many commands
  int writes = 0;
  std::vector<uint8_t> written;  // ids, in order
  std::vector<uint8_t> nav5, sbas, pm2, rxm;
  std::vector<uint8_t> tx;
  ubx::Parser parser;

  FakeGps() : nav5(36), sbas(8), pm2(44), rxm(2) {
    nav5[0] = 0xFF;
    nav5[1] = 0xFF;
    nav5[3] = 3;      // auto 2D/3D
    nav5[12] = 5;     // min elevation
    sbas = {1, 3, 3, 0, 0x51, 0x62, 0x06, 0};
    pm2[0] = 1;
    pm2[5] = 0x90;    // updateEPH and a reserved bit
    pm2[8] = 0xE8;
    pm2[9] = 0x03;
    pm2[12] = 0x10;
    pm2[13] = 0x27;
    rxm = {8, 0};
  }
  std::vector<uint8_t>* setting(uint8_t id) {
    return id == 0x24 ? &nav5 : id == 0x16 ? &sbas : id == 0x3B ? &pm2 : id == 0x11 ? &rxm : nullptr;
  }
  void reply(uint8_t cls, uint8_t id, const std::vector<uint8_t>& p) {
    uint8_t buf[300];
    size_t n = ubx::build(cls, id, p.data(), p.size(), buf, sizeof(buf));
    tx.insert(tx.end(), buf, buf + n);
  }
  void receive(const uint8_t* d, size_t n) {
    for (size_t i = 0; i < n; i++)
      if (parser.feed(d[i]) == ubx::Parser::Result::Complete) handle(parser.message());
  }
  void handle(const ubx::Message& m) {
    if (!alive) return;
    if (dropCommands > 0) {
      dropCommands--;
      return;
    }
    if (m.cls == 0x0A && m.id == 0x04) {
      std::vector<uint8_t> v(70);
      memcpy(v.data(), "1.00 (59842)", 12);
      memcpy(v.data() + 30, "00070000", 8);
      return reply(0x0A, 0x04, v);
    }
    std::vector<uint8_t>* s = setting(m.id);
    if (m.cls != 0x06 || !s) return reply(0x05, 0x00, {m.cls, m.id});
    if (m.len == 0) {
      reply(0x06, m.id, *s);
      return reply(0x05, 0x01, {m.cls, m.id});  // reads are acknowledged too
    }
    writes++;
    written.push_back(m.id);
    if (m.id == refuseWrite) return reply(0x05, 0x00, {m.cls, m.id});
    if (m.id != ignoreWrite) s->assign(m.payload, m.payload + m.len);
    reply(0x05, 0x01, {m.cls, m.id});
  }
};

static FakeGps* s_gps;
static void toGps(const uint8_t* d, size_t n) { s_gps->receive(d, n); }

// Runs until settled. NMEA sits between the answers and must come through whole.
static uint32_t run(Configurator& c, FakeGps& g, uint8_t flags, uint32_t now = 1000) {
  static const char* kNmea = "$GPGLL,3351.00000,S,15112.00000,E,001300.00,A,A*7C\r\n";
  ubx::Parser p;
  std::string nmea, want;
  uint32_t start = now;
  c.start(flags, now);
  while (!c.takeSettled()) {
    TEST_ASSERT_TRUE_MESSAGE(now - start < 60000, "never settled");
    std::vector<uint8_t> in(kNmea, kNmea + strlen(kNmea));
    want += kNmea;
    in.insert(in.end(), g.tx.begin(), g.tx.end());
    g.tx.clear();
    for (uint8_t b : in) {
      auto r = p.feed(b);
      if (r == ubx::Parser::Result::NotUbx) nmea += (char)b;
      if (r == ubx::Parser::Result::Complete) c.onMessage(p.message(), now);
    }
    c.poll(now);
    now += 100;
  }
  TEST_ASSERT_TRUE(nmea == want);
  TEST_ASSERT_FALSE(c.busy());
  return now - start;
}

static void expect(const Configurator& c, State sea, State pan, State save) {
  TEST_ASSERT_EQUAL_INT((int)sea, (int)c.sea());
  TEST_ASSERT_EQUAL_INT((int)pan, (int)c.southPan());
  TEST_ASSERT_EQUAL_INT((int)save, (int)c.powerSave());
}

static FakeGps g;
void setUp() {
  g = FakeGps();
  s_gps = &g;
}
void tearDown() {}

// ---- Tests ----

static void test_build_known_bytes() {
  // The MON-VER and CFG-RXM (power save) messages, byte for byte.
  uint8_t buf[16];
  const uint8_t ver[] = {0xB5, 0x62, 0x0A, 0x04, 0x00, 0x00, 0x0E, 0x34};
  TEST_ASSERT_EQUAL_INT(8, ubx::build(0x0A, 0x04, nullptr, 0, buf, sizeof(buf)));
  TEST_ASSERT_EQUAL_HEX8_ARRAY(ver, buf, 8);
  const uint8_t rxm[] = {0xB5, 0x62, 0x06, 0x11, 0x02, 0x00, 0x08, 0x01, 0x22, 0x92};
  const uint8_t p[] = {8, 1};
  TEST_ASSERT_EQUAL_INT(10, ubx::build(0x06, 0x11, p, 2, buf, sizeof(buf)));
  TEST_ASSERT_EQUAL_HEX8_ARRAY(rxm, buf, 10);
  TEST_ASSERT_EQUAL_INT(0, ubx::build(0x06, 0x11, p, 2, buf, 9));
}

static void test_parser_damage() {
  uint8_t buf[32];
  const uint8_t p[] = {8, 1};
  size_t n = ubx::build(0x06, 0x11, p, 2, buf, sizeof(buf));
  ubx::Parser q;
  buf[7] ^= 1;  // a flipped bit fails the checksum
  for (size_t i = 0; i < n; i++) TEST_ASSERT_TRUE(q.feed(buf[i]) != ubx::Parser::Result::Complete);
  buf[7] ^= 1;
  // A damaged length doesn't swallow the NMEA after it.
  const uint8_t longLen[] = {0xB5, 0x62, 0x06, 0x11, 0xFF, 0xFF};
  for (uint8_t b : longLen) q.feed(b);
  TEST_ASSERT_TRUE(q.feed('$') == ubx::Parser::Result::NotUbx);
  for (size_t i = 0; i < n; i++)
    TEST_ASSERT_TRUE((q.feed(buf[i]) == ubx::Parser::Result::Complete) == (i == n - 1));
}

static void test_all_off_leaves_factory_settings_alone() {
  Configurator c(toGps);
  run(c, g, 0);
  expect(c, State::Ok, State::Ok, State::Ok);
  TEST_ASSERT_EQUAL_INT(0, g.writes);
  TEST_ASSERT_EQUAL_STRING("00070000", c.hardware());
  TEST_ASSERT_EQUAL_STRING("1.00 (59842)", c.software());
}

static void test_sea_and_southpan() {
  Configurator c(toGps);
  run(c, g, gpscfg::kSea | gpscfg::kSouthPan);
  expect(c, State::Ok, State::Ok, State::Ok);
  TEST_ASSERT_EQUAL_INT(2, g.writes);
  TEST_ASSERT_EQUAL_INT(1, g.nav5[0]);  // only the platform model is applied
  TEST_ASSERT_EQUAL_INT(0, g.nav5[1]);
  TEST_ASSERT_EQUAL_INT(5, g.nav5[2]);
  TEST_ASSERT_EQUAL_INT(5, g.nav5[12]);
  const uint8_t sbas[] = {3, 2, 3, 0, 4, 0, 0, 0};
  TEST_ASSERT_EQUAL_HEX8_ARRAY(sbas, g.sbas.data(), 8);
  // Again (the logger restarted but the GPS didn't): nothing to change.
  run(c, g, gpscfg::kSea | gpscfg::kSouthPan);
  TEST_ASSERT_EQUAL_INT(2, g.writes);
  // Off again.
  run(c, g, 0);
  expect(c, State::Ok, State::Ok, State::Ok);
  TEST_ASSERT_EQUAL_INT(0, g.nav5[2]);
  const uint8_t any[] = {1, 3, 3, 0, 0, 0, 0, 0};
  TEST_ASSERT_EQUAL_HEX8_ARRAY(any, g.sbas.data(), 8);
}

static void test_power_save() {
  Configurator c(toGps);
  run(c, g, gpscfg::kPowerSave);
  expect(c, State::Ok, State::Ok, State::Ok);
  TEST_ASSERT_EQUAL_INT(1, g.rxm[1]);
  TEST_ASSERT_EQUAL_INT(8, g.rxm[0]);
  // Cyclic tracking, stay on without a fix, the chip's other flags kept.
  const uint8_t flags[] = {0x00, 0x90, 0x03, 0x00};
  TEST_ASSERT_EQUAL_HEX8_ARRAY(flags, &g.pm2[4], 4);
  TEST_ASSERT_EQUAL_INT(0x3B, g.written[0]);  // the timing before switching it on
  TEST_ASSERT_EQUAL_INT(0x11, g.written[1]);
  // Changing to SouthPAN leaves power save first.
  g.written.clear();
  run(c, g, gpscfg::kSouthPan);
  expect(c, State::Ok, State::Ok, State::Ok);
  TEST_ASSERT_EQUAL_INT(0, g.rxm[1]);
  TEST_ASSERT_EQUAL_INT(0x11, g.written[0]);
  TEST_ASSERT_EQUAL_INT(0x16, g.written[1]);
}

static void test_no_answer() {
  g.alive = false;
  Configurator c(toGps);
  uint32_t ms = run(c, g, gpscfg::kSea);
  expect(c, State::NoAnswer, State::NoAnswer, State::NoAnswer);
  TEST_ASSERT_TRUE(ms < 5000);
}

static void test_lost_commands_are_sent_again() {
  g.dropCommands = 2;
  Configurator c(toGps);
  run(c, g, gpscfg::kSea);
  expect(c, State::Ok, State::Ok, State::Ok);
}

static void test_refused() {
  g.refuseWrite = 0x11;  // e.g. power save with GLONASS on
  Configurator c(toGps);
  run(c, g, gpscfg::kSea | gpscfg::kPowerSave);
  expect(c, State::Ok, State::Ok, State::Refused);
  g = FakeGps();
  g.refuseWrite = 0x3B;  // no timing: it isn't switched on
  run(c, g, gpscfg::kPowerSave);
  expect(c, State::Ok, State::Ok, State::Refused);
  TEST_ASSERT_EQUAL_INT(0, g.rxm[1]);
}

static void test_acknowledged_but_not_applied_is_refused() {
  g.ignoreWrite = 0x16;
  Configurator c(toGps);
  run(c, g, gpscfg::kSouthPan | gpscfg::kSea);
  expect(c, State::Ok, State::Refused, State::Ok);
}

static void test_stop_and_valid() {
  Configurator c(toGps);
  c.start(gpscfg::kSea, 0);
  TEST_ASSERT_TRUE(c.busy());
  expect(c, State::Checking, State::Checking, State::Checking);
  c.stop();
  TEST_ASSERT_FALSE(c.busy());
  TEST_ASSERT_FALSE(c.takeSettled());
  expect(c, State::Unknown, State::Unknown, State::Unknown);
  for (int f = 0; f < 6; f++) TEST_ASSERT_TRUE(gpscfg::valid(f));
  TEST_ASSERT_FALSE(gpscfg::valid(6));  // SouthPAN and power save
  TEST_ASSERT_FALSE(gpscfg::valid(7));
  TEST_ASSERT_FALSE(gpscfg::valid(8));
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_build_known_bytes);
  RUN_TEST(test_parser_damage);
  RUN_TEST(test_all_off_leaves_factory_settings_alone);
  RUN_TEST(test_sea_and_southpan);
  RUN_TEST(test_power_save);
  RUN_TEST(test_no_answer);
  RUN_TEST(test_lost_commands_are_sent_again);
  RUN_TEST(test_refused);
  RUN_TEST(test_acknowledged_but_not_applied_is_refused);
  RUN_TEST(test_stop_and_valid);
  return UNITY_END();
}
