#include "inputs.h"

#include <Arduino.h>

void Button::begin() {
  pinMode(pin_, INPUT_PULLUP);
  state_.begin(digitalRead(pin_) == LOW, millis());
  attachInterruptArg(pin_, onChange, this, CHANGE);
}

void ARDUINO_ISR_ATTR Button::onChange(void* self) {
  Button* b = (Button*)self;
  uint8_t next = (b->head_ + 1) % kChanges;
  if (next == b->tail_) return;  // full of bounce: update() reads the pin itself at the end
  b->changes_[b->head_].ms = millis();
  b->changes_[b->head_].low = digitalRead(b->pin_) == LOW;
  b->head_ = next;
}

void Button::update(uint32_t) {
  while (tail_ != head_) {
    state_.level(changes_[tail_].low, changes_[tail_].ms);
    tail_ = (tail_ + 1) % kChanges;
  }
  state_.level(digitalRead(pin_) == LOW, millis());
}
