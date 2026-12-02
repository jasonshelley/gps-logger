#pragma once
// Pure helpers for the data streams (docs/data-format.md): the per-row check
// value and the file path for a stream and day. No Arduino or SD code, so the
// native unit tests build this file on its own.

#include <stddef.h>
#include <stdint.h>
#include <time.h>

namespace rowcheck {

// CRC-16/CCITT-FALSE: polynomial 0x1021, initial value 0xFFFF, no reflection,
// no final XOR. The CRC of "123456789" is 0x29B1.
uint16_t crc16(const char* s, size_t n);

// Seals a row: appends ",XXXX\n", where XXXX is the CRC-16 of the 'len'
// characters before it, as four upper-case hex digits. 'buf' holds 'len'
// characters (no newline) and has room for 'cap' bytes including the final
// NUL. Returns the new length, or 0 if it doesn't fit (buf is then unchanged).
size_t seal(char* buf, size_t len, size_t cap);

// True if the line (without its newline; a trailing '\r' is allowed) ends
// with ",XXXX" and XXXX is the CRC-16 of everything before that comma.
bool verify(const char* line, size_t len);

// "/data/<stream>/YYYY/YYYYMMDD.csv" for the UTC day of 'utc', or
// "/data/<stream>/undated.csv" when utc is 0 (the clock wasn't set yet).
// Returns false if it doesn't fit in 'cap'.
bool streamPath(const char* stream, time_t utc, char* out, size_t cap);

// The folder that holds 'utc''s file: "/data/<stream>/YYYY", or "/data/<stream>" for utc 0.
bool streamDir(const char* stream, time_t utc, char* out, size_t cap);

}  // namespace rowcheck
