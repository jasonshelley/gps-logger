#pragma once
#include <stdint.h>
#include <string.h>
#include <deque>
#include <vector>
struct FakeQueue {
  size_t cap, item;
  std::deque<std::vector<uint8_t>> q;
};
typedef FakeQueue* QueueHandle_t;
#define pdTRUE 1
inline QueueHandle_t xQueueCreate(size_t n, size_t item) { return new FakeQueue{n, item, {}}; }
inline int xQueueSend(QueueHandle_t h, const void* v, int) {
  if (h->q.size() >= h->cap) return 0;
  h->q.emplace_back((const uint8_t*)v, (const uint8_t*)v + h->item);
  return pdTRUE;
}
inline int xQueueReceive(QueueHandle_t h, void* v, int) {
  if (h->q.empty()) return 0;
  memcpy(v, h->q.front().data(), h->item);
  h->q.pop_front();
  return pdTRUE;
}
inline void xQueueReset(QueueHandle_t h) { h->q.clear(); }
