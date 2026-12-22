#include "ubx.h"

#include <string.h>

namespace ubx {

size_t build(uint8_t cls, uint8_t id, const uint8_t* payload, size_t len, uint8_t* out, size_t outSize) {
  if (len > kMaxPayload || len + kOverhead > outSize) return 0;
  out[0] = 0xB5;
  out[1] = 0x62;
  out[2] = cls;
  out[3] = id;
  out[4] = (uint8_t)len;
  out[5] = (uint8_t)(len >> 8);
  if (len) memcpy(out + 6, payload, len);
  uint8_t a = 0, b = 0;
  for (size_t i = 2; i < 6 + len; i++) {
    a += out[i];
    b += a;
  }
  out[6 + len] = a;
  out[7 + len] = b;
  return len + kOverhead;
}

Parser::Result Parser::feed(uint8_t c) {
  switch (state_) {
    case 0:
      if (c != 0xB5) return Result::NotUbx;  // never in NMEA, which is plain ASCII
      state_ = 1;
      return Result::Taken;
    case 1:
      if (c == 0x62) {
        state_ = 2;
        a_ = b_ = 0;
        return Result::Taken;
      }
      state_ = c == 0xB5 ? 1 : 0;
      return state_ ? Result::Taken : Result::NotUbx;
    case 2:
      m_.cls = c;
      sum(c);
      state_ = 3;
      return Result::Taken;
    case 3:
      m_.id = c;
      sum(c);
      state_ = 4;
      return Result::Taken;
    case 4:
      m_.len = c;
      sum(c);
      state_ = 5;
      return Result::Taken;
    case 5:
      m_.len |= (uint16_t)c << 8;
      sum(c);
      at_ = 0;
      // Longer than anything asked for: a damaged length. Don't swallow NMEA for it.
      state_ = m_.len > kMaxPayload ? 0 : m_.len ? 6 : 7;
      return Result::Taken;
    case 6:
      m_.payload[at_++] = c;
      sum(c);
      if (at_ == m_.len) state_ = 7;
      return Result::Taken;
    case 7:
      state_ = c == a_ ? 8 : 0;
      return Result::Taken;
    default:
      state_ = 0;
      return c == b_ ? Result::Complete : Result::Taken;
  }
}

}  // namespace ubx
