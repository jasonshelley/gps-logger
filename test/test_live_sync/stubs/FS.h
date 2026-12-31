#pragma once
#include <Arduino.h>
#include <memory>
#include <string>
#define FILE_READ "r"
#define FILE_WRITE "w"
#define FILE_APPEND "a"

struct OpenFile;
class File {
 public:
  File() {}
  explicit File(std::shared_ptr<OpenFile> f) : f_(f) {}
  explicit operator bool() const { return f_ != nullptr; }
  const char* name() const;
  bool isDirectory() const;
  size_t size() const;
  bool seek(uint32_t at);
  int read();
  size_t read(uint8_t* b, size_t n);
  size_t write(uint8_t c) { return write(&c, 1); }
  size_t write(const uint8_t* b, size_t n);
  size_t print(const char* s) { return write((const uint8_t*)s, strlen(s)); }
  size_t printf(const char* f, ...) __attribute__((format(printf, 2, 3)));
  File openNextFile();
  void close() { f_.reset(); }

 private:
  std::shared_ptr<OpenFile> f_;
};
