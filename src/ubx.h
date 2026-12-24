#pragma once
// u-blox UBX messages: building them, and picking them out of the GPS's serial
// stream, where they arrive between the NMEA sentences. No Arduino code, so the
// native tests cover it (test/test_gps_config).
//
// A message is B5 62, class, id, length (u16 LE), payload, and two checksum
// bytes (8-bit Fletcher over class to payload).

#include <stddef.h>
#include <stdint.h>

namespace ubx {

static const size_t kMaxPayload = 256;  // MON-VER is the longest asked for: 40 + 30 per extension
static const size_t kOverhead = 8;

struct Message {
  uint8_t cls = 0, id = 0;
  uint16_t len = 0;
  uint8_t payload[kMaxPayload] = {};
};

// Writes the message into 'out' and returns its length, or 0 if it doesn't fit.
size_t build(uint8_t cls, uint8_t id, const uint8_t* payload, size_t len, uint8_t* out, size_t outSize);

class Parser {
 public:
  enum class Result {
    NotUbx,   // give the byte to the NMEA parser
    Taken,    // part of a UBX message
    Complete  // the last byte of a good one: see message()
  };
  Result feed(uint8_t b);
  const Message& message() const { return m_; }
  void reset() { state_ = 0; }

 private:
  void sum(uint8_t b) {
    a_ += b;
    b_ += a_;
  }
  uint8_t state_ = 0;
  uint16_t at_ = 0;
  uint8_t a_ = 0, b_ = 0;
  Message m_;
};

}  // namespace ubx
