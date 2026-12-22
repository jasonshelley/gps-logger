#include "gps_config.h"

#include <string.h>

namespace gpscfg {

// Class and id of each message.
static const uint8_t kAck = 0x05, kNakId = 0x00, kAckId = 0x01;
static const uint8_t kCfg = 0x06, kNav5 = 0x24, kSbas = 0x16, kPm2 = 0x3B, kRxm = 0x11;
static const uint8_t kMon = 0x0A, kVer = 0x04;

static const uint32_t kTimeoutMs = 1200;  // at 9600 baud an answer can wait behind a second's NMEA
static const uint8_t kTries = 3;

static const uint8_t kModelPortable = 0, kModelSea = 5;
static const uint32_t kScanPrn122 = 1UL << 2;  // scanmode1's bit 0 is PRN 120
static const uint32_t kPm2StayOn = 1UL << 16;  // doNotEnterOff: keep searching when there's no fix
static const uint32_t kPm2ModeMask = 3UL << 17, kPm2Cyclic = 1UL << 17;

static uint32_t get32(const uint8_t* p) {
  return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}
static void put32(uint8_t* p, uint32_t v) {
  for (int i = 0; i < 4; i++) p[i] = (uint8_t)(v >> (8 * i));
}

const char* stateName(State s) {
  switch (s) {
    case State::Checking: return "checking";
    case State::Ok: return "ok";
    case State::Refused: return "refused";
    case State::NoAnswer: return "no_answer";
    default: return "unknown";
  }
}

void Configurator::start(uint8_t flags, uint32_t nowMs) {
  flags_ = flags;
  settled_ = false;
  sea_ = southPan_ = powerSave_ = State::Checking;
  go(Step::Version, nowMs);
}

void Configurator::stop() {
  phase_ = Phase::Idle;
  step_ = Step::End;
  settled_ = false;
  sea_ = southPan_ = powerSave_ = State::Unknown;
}

bool Configurator::takeSettled() {
  bool s = settled_;
  settled_ = false;
  return s;
}

void Configurator::go(Step s, uint32_t nowMs) {
  step_ = s;
  tries_ = 0;
  if (s == Step::End) {
    phase_ = Phase::Idle;
    settled_ = true;
    return;
  }
  phase_ = Phase::Read;
  send(nowMs);
}

// Leaving power save comes before the corrections, and entering it after them.
void Configurator::next(uint32_t nowMs) {
  bool save = flags_ & kPowerSave;
  switch (step_) {
    case Step::Version: return go(save ? Step::Sea : Step::PowerMode, nowMs);
    case Step::Sea: return go(Step::SouthPan, nowMs);
    case Step::SouthPan: return go(save ? Step::PowerTiming : Step::End, nowMs);
    case Step::PowerTiming: return go(Step::PowerMode, nowMs);
    case Step::PowerMode: return go(save ? Step::End : Step::Sea, nowMs);
    default: return;
  }
}

void Configurator::finish(State s, uint32_t nowMs) {
  switch (step_) {
    case Step::Version:
      if (s != State::Ok) {  // it won't answer the rest either
        sea_ = southPan_ = powerSave_ = s;
        return go(Step::End, nowMs);
      }
      break;
    case Step::Sea: sea_ = s; break;
    case Step::SouthPan: southPan_ = s; break;
    case Step::PowerTiming:
      if (s != State::Ok) {  // don't switch it on with unknown timing
        powerSave_ = s;
        return go(Step::End, nowMs);
      }
      break;
    case Step::PowerMode: powerSave_ = s; break;
    default: break;
  }
  next(nowMs);
}

static void idsOf(int step, uint8_t& cls, uint8_t& id) {
  static const uint8_t kIds[] = {kVer, kNav5, kSbas, kPm2, kRxm};
  cls = step == 0 ? kMon : kCfg;
  id = kIds[step];
}

void Configurator::send(uint32_t nowMs) {
  uint8_t buf[1 + ubx::kMaxPayload + ubx::kOverhead];
  // The module sleeps between fixes in power save, and the first byte only wakes it.
  buf[0] = 0xFF;
  uint8_t cls, id;
  idsOf((int)step_, cls, id);
  size_t n = phase_ == Phase::Write ? ubx::build(cls, id, out_.payload, out_.len, buf + 1, sizeof(buf) - 1)
                                    : ubx::build(cls, id, nullptr, 0, buf + 1, sizeof(buf) - 1);
  write_(buf, n + 1);
  tries_++;
  sentMs_ = nowMs;
}

void Configurator::poll(uint32_t nowMs) {
  if (phase_ == Phase::Idle || nowMs - sentMs_ < kTimeoutMs) return;
  if (tries_ < kTries) return send(nowMs);
  finish(State::NoAnswer, nowMs);
}

// The fields this file uses are there.
static bool longEnough(uint8_t id, uint16_t len) {
  switch (id) {
    case kNav5: return len >= 36;
    case kSbas: return len >= 8;
    case kPm2: return len >= 44;
    case kRxm: return len >= 2;
    default: return false;
  }
}

bool Configurator::asWanted(const ubx::Message& m) const {
  const uint8_t* p = m.payload;
  switch (step_) {
    case Step::Sea:
      return (p[2] == kModelSea) == ((flags_ & kSea) != 0);
    case Step::SouthPan: {
      bool ours = (p[0] & 3) == 3 && p[1] == 2 && p[3] == 0 && get32(p + 4) == kScanPrn122;
      return ours == ((flags_ & kSouthPan) != 0);
    }
    case Step::PowerTiming: {
      uint32_t f = get32(p + 4);
      return (f & kPm2ModeMask) == kPm2Cyclic && (f & kPm2StayOn) && get32(p + 8) == 1000;
    }
    case Step::PowerMode:
      return (p[1] == 1) == ((flags_ & kPowerSave) != 0);
    default:
      return true;
  }
}

// Changes only the fields that matter; the rest stay as the chip had them.
void Configurator::change(ubx::Message& m) const {
  uint8_t* p = m.payload;
  switch (step_) {
    case Step::Sea:
      p[0] = 1;  // mask: apply the platform model only
      p[1] = 0;
      p[2] = (flags_ & kSea) ? kModelSea : kModelPortable;
      break;
    case Step::SouthPan:
      if (flags_ & kSouthPan) {
        // Geoscience Australia's settings: PRN 122 only, test mode on (it still
        // sends message type 0), corrections yes, ranging and integrity no.
        p[0] = 3;
        p[1] = 2;
        p[2] = 3;
        p[3] = 0;
        put32(p + 4, kScanPrn122);
      } else {
        // Back to any SBAS satellite, for corrections and ranging.
        p[0] = 1;
        p[1] = 3;
        p[2] = 3;
        p[3] = 0;
        put32(p + 4, 0);
      }
      break;
    case Step::PowerTiming:
      put32(p + 4, (get32(p + 4) & ~kPm2ModeMask) | kPm2Cyclic | kPm2StayOn);
      put32(p + 8, 1000);  // a fix a second, as without it
      break;
    case Step::PowerMode:
      p[1] = (flags_ & kPowerSave) ? 1 : 0;
      break;
    default:
      break;
  }
}

static void copyText(char* out, size_t size, const uint8_t* in, size_t len) {
  size_t n = 0;
  for (; n < len && n < size - 1 && in[n] >= 0x20 && in[n] < 0x7F; n++) out[n] = (char)in[n];
  out[n] = 0;
}

void Configurator::onMessage(const ubx::Message& m, uint32_t nowMs) {
  if (phase_ == Phase::Idle) return;
  uint8_t cls, id;
  idsOf((int)step_, cls, id);

  if (m.cls == kAck) {
    if (m.len < 2 || m.payload[0] != cls || m.payload[1] != id) return;
    if (m.id == kNakId) return finish(State::Refused, nowMs);
    // The chip also acknowledges the reads. One arriving late could pass for the
    // write's, which does no harm: what counts is the setting read back.
    if (m.id == kAckId && phase_ == Phase::Write) {
      phase_ = Phase::Verify;
      tries_ = 0;
      send(nowMs);
    }
    return;
  }

  if (m.cls != cls || m.id != id || phase_ == Phase::Write) return;
  if (step_ == Step::Version) {
    if (m.len < 40) return;
    copyText(sw_, sizeof(sw_), m.payload, 30);
    copyText(hw_, sizeof(hw_), m.payload + 30, 10);
    return finish(State::Ok, nowMs);
  }
  if (!longEnough(id, m.len)) return finish(State::Refused, nowMs);
  if (asWanted(m)) return finish(State::Ok, nowMs);
  if (phase_ == Phase::Verify) {
    // Perhaps a late answer from before the write: ask again before giving up.
    if (tries_ < kTries) return send(nowMs);
    return finish(State::Refused, nowMs);
  }
  out_ = m;
  change(out_);
  phase_ = Phase::Write;
  tries_ = 0;
  send(nowMs);
}

}  // namespace gpscfg
