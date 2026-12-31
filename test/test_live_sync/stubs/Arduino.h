#pragma once
// Just enough Arduino for the sync's own code to run on the host, on a pretend
// clock: time only passes in delay() and while the pretend card works.
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#define LOW 0
#define HIGH 1
#define INPUT_PULLUP 5
#define CHANGE 3
#define ARDUINO_ISR_ATTR

uint32_t millis();
void delay(uint32_t ms);
int digitalRead(uint8_t pin);
inline void pinMode(uint8_t, uint8_t) {}
void attachInterruptArg(uint8_t pin, void (*fn)(void*), void* arg, int mode);

struct FakeSerial {
  bool on = false;
  void printf(const char* f, ...) __attribute__((format(printf, 2, 3))) {
    if (!on) return;
    va_list a;
    va_start(a, f);
    vprintf(f, a);
    va_end(a);
  }
  void println(const char* s = "") { printf("%s\n", s); }
  void write(const uint8_t*, size_t) {}
};
extern FakeSerial Serial;
