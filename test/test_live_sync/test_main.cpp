// Recording while a phone syncs: the logger's real sync, log, card and button
// code (src/ble_transfer.cpp, datalog.cpp, storage.cpp, syncstore.cpp, inputs.cpp)
// against a pretend card, radio, GPS and phone, on a pretend clock.
//   pio test -e native -f test_live_sync
//
// A fix comes every second and buttons are pressed throughout, while the phone
// syncs, drops out part way, comes back and starts fresh. Then every fix and press
// must be on the card once, and the phone's copy must match the card byte for byte.

#include <unity.h>

#include <algorithm>
#include <map>
#include <random>
#include <set>

// The code under test. Each has its own namespace.
#include "../../src/crc32.cpp"
#include "../../src/datalog.cpp"
#include "../../src/inputs.cpp"
#include "../../src/storage.cpp"
#include "../../src/syncstore.cpp"
#include "../../src/ble_transfer.cpp"

static std::mt19937 rng;
static uint32_t rnd(uint32_t n) { return rng() % n; }

FakeSerial Serial;
FakeSD SD;

// ---- The clock, and what happens as it moves ----

static uint32_t s_ms = 0;     // runs on from one test to the next, as millis() would
static uint32_t s_epoch = 0;  // when this test began
static const time_t kStart = 1798501800;  // 2026-12-28T23:50:00Z: midnight UTC comes 10 minutes in
static time_t utcNow() { return kStart + (s_ms - s_epoch) / 1000; }

static uint32_t s_fixesSent = 0;            // one a second
static std::deque<uint32_t> s_uart;         // fixes the GPS has sent and the loop hasn't read
static const size_t kUartFixes = 4096 / 480;  // what the serial buffer holds
static uint32_t s_overruns = 0;
static size_t s_mostWaiting = 0;
static bool s_logging = true;               // the GPS is sending

static bool s_down = false;                 // the button
static uint32_t s_nextEdge = 3000;
static uint32_t s_presses = 0;
static void (*s_isr)(void*) = nullptr;
static void* s_isrArg = nullptr;

static std::deque<std::pair<uint32_t, std::vector<uint8_t>>> s_air;  // on its way to the phone, by arrival

static void passTime(uint32_t ms) {
  while (ms--) {
    s_ms++;
    if (s_logging && s_ms % 1000 == 0) {
      if (s_uart.size() >= kUartFixes) s_overruns++;
      s_uart.push_back(++s_fixesSent);
      s_mostWaiting = std::max(s_mostWaiting, s_uart.size());
    }
    if (s_isr && s_ms >= s_nextEdge && (s_logging || s_down)) {
      s_down = !s_down;
      if (!s_down) s_presses++;
      s_nextEdge = s_ms + (s_down ? 80 + rnd(300) : 300 + rnd(6000));  // quick presses, some close together
      s_isr(s_isrArg);
    }
  }
}

uint32_t millis() { return s_ms; }
void delay(uint32_t ms) { passTime(ms); }
int digitalRead(uint8_t) { return s_down ? LOW : HIGH; }
void attachInterruptArg(uint8_t, void (*fn)(void*), void* arg, int) {
  s_isr = fn;
  s_isrArg = arg;
}

// ---- The card ----

static std::map<std::string, std::string> s_files;
static std::set<std::string> s_dirs;
static std::multiset<std::string> s_open;  // paths open now
static uint32_t s_clashes = 0;             // a file changed while it was open elsewhere
static uint32_t s_cardOutUntil = 0;        // the card fails until then

struct OpenFile {
  std::string path, name;
  bool dir = false, writing = false;
  size_t at = 0, size = 0, end = 0;  // 'size' as of opening, as FatFs keeps it
  std::vector<std::string> entries;
  ~OpenFile() { s_open.erase(s_open.find(path)); }
};
static bool cardOut() { return s_ms < s_cardOutUntil; }
static std::string parent(const std::string& p) { return p.substr(0, p.rfind('/')); }
static void touch(const std::string& p) {
  for (const std::string& o : s_open)
    if (o == p || o.compare(0, p.size() + 1, p + "/") == 0) s_clashes++;
}

bool FakeSD::begin(int, int, int) { passTime(20); return !cardOut(); }
void FakeSD::end() {}
bool FakeSD::exists(const char* p) { passTime(2); return !cardOut() && (s_files.count(p) || s_dirs.count(p)); }
bool FakeSD::mkdir(const char* p) {
  passTime(5);
  if (cardOut() || (!parent(p).empty() && !s_dirs.count(parent(p)))) return false;
  return s_dirs.insert(p).second;
}
bool FakeSD::rmdir(const char* p) { return s_dirs.erase(p) > 0; }
bool FakeSD::remove(const char* p) {
  passTime(5);
  touch(p);
  return !cardOut() && s_files.erase(p) > 0;
}
bool FakeSD::rename(const char* from, const char* to) {
  passTime(8);
  if (cardOut() || exists(to) || !s_dirs.count(parent(to))) return false;
  touch(from);
  std::string f = from, t = to;
  if (s_files.count(f)) {
    s_files[t] = s_files[f];
    s_files.erase(f);
    return true;
  }
  if (!s_dirs.count(f)) return false;
  std::map<std::string, std::string> files;
  for (auto& kv : s_files)
    files[kv.first.compare(0, f.size() + 1, f + "/") == 0 ? t + kv.first.substr(f.size()) : kv.first] = kv.second;
  std::set<std::string> dirs;
  for (auto& d : s_dirs) dirs.insert(d == f || d.compare(0, f.size() + 1, f + "/") == 0 ? t + d.substr(f.size()) : d);
  s_files = files;
  s_dirs = dirs;
  return true;
}
File FakeSD::open(const char* p, const char* mode) {
  passTime(4);
  if (cardOut()) return File();
  std::string path = p;
  auto f = std::make_shared<OpenFile>();
  s_open.insert(path);  // OpenFile's destructor takes it out again
  f->path = path;
  f->name = path.substr(path.rfind('/') + 1);
  s_open.erase(s_open.find(path));
  if (*mode != 'r') {
    touch(path);
    s_open.insert(path);
    if (!s_dirs.count(parent(path))) return File();
    if (*mode == 'w') s_files[path].clear();
    f->writing = true;
    f->at = f->size = s_files[path].size();
    return File(f);
  }
  s_open.insert(path);
  if (s_dirs.count(path)) {
    f->dir = true;
    for (auto& kv : s_files)
      if (parent(kv.first) == path) f->entries.push_back(kv.first);
    for (auto& d : s_dirs)
      if (parent(d) == path) f->entries.push_back(d);
    return File(f);
  }
  if (!s_files.count(path)) return File();
  f->size = s_files[path].size();
  return File(f);
}
const char* File::name() const { return f_->name.c_str(); }
bool File::isDirectory() const { return f_->dir; }
size_t File::size() const { return f_->size; }
bool File::seek(uint32_t at) {
  if (at > f_->size) return false;
  f_->at = at;
  return true;
}
int File::read() {
  uint8_t b;
  return read(&b, 1) == 1 ? b : -1;
}
size_t File::read(uint8_t* b, size_t n) {
  if (cardOut()) return 0;
  n = std::min(n, f_->size - f_->at);
  static uint32_t s_bytes = 0;
  s_bytes += n;
  passTime(s_bytes / 400);  // 400 KB/s
  s_bytes %= 400;
  memcpy(b, s_files[f_->path].data() + f_->at, n);
  f_->at += n;
  return n;
}
size_t File::write(const uint8_t* b, size_t n) {
  passTime(rnd(50) ? 3 : 250);  // cards stop to tidy up now and then
  if (cardOut() || !f_->writing) return 0;
  s_files[f_->path].append((const char*)b, n);
  f_->size += n;
  return n;
}
size_t File::printf(const char* f, ...) {
  char buf[256];
  va_list a;
  va_start(a, f);
  int n = vsnprintf(buf, sizeof(buf), f, a);
  va_end(a);
  return write((const uint8_t*)buf, n);
}
File File::openNextFile() {
  passTime(3);
  if (f_->end >= f_->entries.size()) return File();
  return SD.open(f_->entries[f_->end++].c_str());
}

// ---- The rest of the logger, as far as the sync needs it ----

namespace clk {
bool isSet() { return true; }
time_t now() { return utcNow(); }
}
namespace anglers {
static Angler s_a;
int count() { return 2; }
int buttons() { return 2; }
const Angler& get(int) { return s_a; }
bool validName(const char*, size_t) { return true; }
SetResult set(const Angler*, int, char*, size_t) { return SetResult::Applied; }
}
namespace trip {
static Meter s_m;
const Meter& meter() { return s_m; }
void home(bool& set, double&, double&, uint16_t&) { set = false; }
void setHome(bool, double, double, uint16_t) {}
bool atHome() { return true; }
void restart(uint32_t) {}
}
namespace demo {
bool on() { return false; }
void set(bool) {}
}
namespace tracklog {
void logHome(uint32_t) {}
}
namespace gpsrx {
static TinyGPSPlus s_p;
static gpscfg::Configurator s_c([](const uint8_t*, size_t) {});
TinyGPSPlus& parser() { return s_p; }
const gpscfg::Configurator& config() { return s_c; }
bool powered() { return true; }
uint8_t features() { return 0; }
bool setFeatures(uint8_t) { return true; }
uint8_t fixQuality() { return 1; }
}
namespace levels {
uint8_t bright() { return 90; }
uint8_t dim() { return 5; }
bool set(uint8_t b, uint8_t d) { return valid(b, d); }
}
namespace ota {
Error begin(uint32_t, uint32_t, bool) { return OK; }
Error write(uint32_t, const uint8_t*, size_t) { return OK; }
Error finish(const uint8_t*, size_t) { return OK; }
void abort() {}
bool active() { return false; }
uint32_t received() { return 0; }
uint32_t size() { return 1; }
uint32_t incomingBuild() { return 0; }
uint32_t runningBuild() { return 1; }
uint32_t maxSize() { return 1; }
uint8_t runningSlot() { return 0; }
Result lastResult() { return RESULT_NONE; }
bool keyReady() { return true; }
const char* errorText(Error) { return ""; }
}

static Button* s_button = nullptr;
static uint32_t s_counted = 0;  // catches

// main.cpp's record() and meanwhile(), with a number for each fix and catch.
static void record() {
  while (!s_uart.empty()) {
    char row[64];
    time_t t = utcNow();
    struct tm tm;
    gmtime_r(&t, &tm);
    size_t n = strftime(row, sizeof(row), "%Y-%m-%dT%H:%M:%SZ", &tm);
    snprintf(row + n, sizeof(row) - n, ",fix#%lu,-37.812345,148.612345", (unsigned long)s_uart.front());
    s_uart.pop_front();
    datalog::append(datalog::Track, t, row);
  }
  while (s_button->takePress()) {
    char row[64];
    time_t t = utcNow();
    struct tm tm;
    gmtime_r(&t, &tm);
    size_t n = strftime(row, sizeof(row), "%Y-%m-%dT%H:%M:%SZ", &tm);
    snprintf(row + n, sizeof(row) - n, ",1,%lu,catch#%lu", (unsigned long)s_ms, (unsigned long)++s_counted);
    datalog::append(datalog::Events, t, row);
  }
}
static void meanwhile() {
  s_button->update(s_ms);
  record();
}

// ---- The phone ----

static bool s_up = false;
static NimBLEConnInfo s_info;
static NimBLEServer* server() { return NimBLEDevice::server(); }
static void drop() {
  if (!s_up) return;
  s_up = false;
  s_air.clear();
  server()->cb->onDisconnect(server(), s_info, 0);
  NimBLEDevice::startAdvertising();
}
void NimBLEServer::disconnect(uint16_t) { drop(); }
bool NimBLECharacteristic::notify(const uint8_t* d, size_t n, uint16_t) {
  size_t waiting = 0;
  for (auto& a : s_air) waiting += a.first > s_ms;
  if (!s_up || waiting >= 12) return false;  // out of buffers
  uint32_t at = s_air.empty() ? s_ms + 8 : std::max(s_ms + 8, s_air.back().first + (rnd(2) ? 8 : 0));
  s_air.push_back({at, std::vector<uint8_t>(d, d + n)});
  return true;
}

struct Phone {
  typedef std::pair<uint8_t, uint32_t> Key;  // stream, day
  std::map<Key, std::string> copy;           // saved and acknowledged
  std::string piece;
  Key key;
  uint32_t start = 0, length = 0;
  bool wantFresh = false;
  time_t freshFrom = 0;
  int freshDone = 0, pieces = 0, errors = 0, syncs = 0, unread = 0;
  bool synced = false;  // everything as of the last SYNC_DONE

  void send(std::vector<uint8_t> c) {
    NimBLECharacteristic& rx = server()->service.rx;
    rx.value.assign(c.begin(), c.end());
    rx.cb->onWrite(&rx, s_info);
  }
  void connect() {
    s_up = true;
    synced = false;
    NimBLEDevice::stopAdvertising();
    server()->cb->onConnect(server(), s_info);
    std::vector<uint8_t> hello(17, 7);
    hello[0] = 0x01;
    send(hello);
  }
  void on(const std::vector<uint8_t>& e) {
    const uint8_t* b = e.data();
    auto u32 = [&](int i) { return bletx::get32(b + i); };
    switch (b[0]) {
      case 0x81: TEST_ASSERT_EQUAL_UINT8(6, b[1]); return send({0x10});
      case 0x8B: return send({0x11});
      case 0x8C:
        key = {b[1], u32(2)};
        start = u32(6);
        length = u32(10);
        piece.clear();
        TEST_ASSERT_TRUE(length > 0 && length <= 64 * 1024);
        return;
      case 0x90:
        TEST_ASSERT_EQUAL_UINT32(start + piece.size(), u32(1));
        piece.append((const char*)b + 5, e.size() - 5);
        return;
      case 0x8D: {
        TEST_ASSERT_EQUAL_UINT32(length, piece.size());
        uint32_t crc = crc32Update(0, (const uint8_t*)piece.data(), piece.size());
        TEST_ASSERT_EQUAL_HEX32(crc, u32(10));
        // What's saved up to where this starts, then this: a piece that was saved but whose ACK was lost comes again.
        std::string& c = copy[key];
        TEST_ASSERT_TRUE(start <= c.size());
        c.resize(start);
        c += piece;
        pieces++;
        std::vector<uint8_t> ack(e.begin(), e.end());
        ack[0] = 0x12;
        return send(ack);
      }
      case 0x8F: return send({0x11});
      case 0x8E:
        syncs++;
        unread += b[1];
        if (wantFresh) {
          std::vector<uint8_t> c = {0x1A, 'F', 'R', 'E', 'S', 'H'};
          for (int i = 0; i < 4; i++) c.push_back((uint32_t)freshFrom >> (8 * i));
          return send(c);
        }
        synced = true;
        return;
      case 0x9A:
        wantFresh = false;
        freshDone++;
        copy.clear();  // the app sets the old copies aside: the files begin again
        return send({0x10});
      case 0xEE: errors++; return drop();
    }
  }
};
static Phone phone;

// One pass of main.cpp's loop.
static void pass() {
  s_button->update(s_ms);
  record();
  storage::ensureMounted(s_ms);
  bletx::loop(s_ms);
  datalog::tick(s_ms);
  passTime(bletx::status().sending ? 1 : 10);
  while (s_up && !s_air.empty() && s_air.front().first <= s_ms) {
    std::vector<uint8_t> e = s_air.front().second;
    s_air.pop_front();
    phone.on(e);
  }
}
static void run(uint32_t ms) {
  uint32_t until = s_ms + ms;
  while (s_ms < until) pass();
}

static void begin(uint32_t seed) {
  rng.seed(seed);
  s_epoch = s_ms;
  s_fixesSent = s_presses = s_counted = s_overruns = s_clashes = 0;
  s_mostWaiting = 0;
  s_uart.clear();
  s_air.clear();
  s_down = false;
  s_nextEdge = s_ms + 9000;
  s_logging = true;
  s_cardOutUntil = 0;
  s_files.clear();
  s_dirs = {""};
  phone = Phone();
  delete s_button;
  s_button = new Button(1, 50, 2000);
  s_button->begin();
  storage::markFailed();
  passTime(6000);
  s_uart.clear();
  s_fixesSent = s_overruns = 0;
  s_mostWaiting = 0;
  storage::ensureMounted(s_ms);
  storage::setMeanwhile(meanwhile);
  bletx::start();
}

// A season on the card: 'days' days, and 'today' bytes of track already logged today.
static void fillCard(int days, size_t today) {
  for (const char* d : {"/data", "/data/track", "/data/events", "/data/power", "/data/track/2026", "/data/events/2026", "/data/power/2026"})
    s_dirs.insert(d);
  for (int i = 0; i <= days; i++) {
    time_t t = kStart - (time_t)i * 86400;
    for (const char* s : {"track", "events", "power"}) {
      char path[64], day[24];
      TEST_ASSERT_TRUE(rowcheck::streamPath(s, t, path, sizeof(path)));
      struct tm tm;
      gmtime_r(&t, &tm);
      strftime(day, sizeof(day), "%Y-%m-%dT01:00:00Z", &tm);
      std::string& f = s_files[path];
      f = "time_utc,old,check\n";
      size_t want = i == 0 && *s == 't' ? today : 600;
      while (f.size() < want) f += std::string(day) + ",old,-37.812345,148.612345,0000\n";
    }
  }
}

static int countOf(const std::string& what, const std::map<std::string, std::string>& files) {
  int n = 0;
  for (auto& kv : files)
    for (size_t at = kv.second.find(what); at != std::string::npos; at = kv.second.find(what, at + 1)) n++;
  return n;
}

// Stops the GPS and the buttons, lets the phone catch up, and checks everything.
static void finish() {
  s_cardOutUntil = 0;
  s_logging = false;
  run(10000);
  drop();
  for (int i = 0; i < 40 && !(s_up && phone.synced && !phone.wantFresh); i++) {
    drop();
    run(500);
    phone.connect();
    run(60000);
  }
  TEST_ASSERT_TRUE_MESSAGE(phone.synced, "the phone never caught up");
  TEST_ASSERT_EQUAL_UINT32_MESSAGE(0, s_overruns, "GPS sentences lost");
  TEST_ASSERT_EQUAL_UINT32_MESSAGE(0, s_clashes, "a file was changed while open");
  TEST_ASSERT_EQUAL_UINT32_MESSAGE(0, datalog::queued(), "rows still waiting");
  TEST_ASSERT_EQUAL_UINT32_MESSAGE(s_presses, s_counted, "catches lost or doubled");
  // Every fix and catch is on the card, once in /data or, from before Start fresh, in the archive. (An archive keeps the
  // whole of the day it split, so what was logged after the press is in it too.)
  std::map<std::string, int> seen;
  for (auto& kv : s_files) {
    if (kv.first.find(".csv") == std::string::npos) continue;
    size_t at = 0;
    std::map<std::string, int> inFile;
    while (at < kv.second.size()) {
      size_t nl = kv.second.find('\n', at);
      TEST_ASSERT_TRUE_MESSAGE(nl != std::string::npos, "half a row");
      std::string row = kv.second.substr(at, nl - at);
      at = nl + 1;
      size_t id = row.find(",fix#");
      if (id == std::string::npos) id = row.find(",catch#");
      if (id == std::string::npos) continue;
      TEST_ASSERT_TRUE_MESSAGE(rowcheck::verify(row.c_str(), row.size()), ("damaged: " + kv.first + ": " + row).c_str());
      std::string what = row.substr(id, row.find(',', id + 1) - id);
      TEST_ASSERT_TRUE_MESSAGE(++inFile[what] == 1, (kv.first + " has twice: " + what).c_str());
      seen[(kv.first.compare(0, 5, "/data") == 0 ? "" : "archive ") + what]++;
    }
  }
  auto check = [&](const char* kind, uint32_t n) {
    for (uint32_t i = 1; i <= n; i++) {
      std::string id = std::string(",") + kind + "#" + std::to_string(i);
      int live = seen.count(id) ? seen[id] : 0, old = seen.count("archive " + id) ? seen["archive " + id] : 0;
      TEST_ASSERT_TRUE_MESSAGE(live <= 1 && live + old >= 1, (id + " live " + std::to_string(live) + " archived " + std::to_string(old)).c_str());
    }
  };
  check("fix", s_fixesSent);
  check("catch", s_counted);
  // The phone has the live streams, byte for byte.
  size_t streams = 0;
  for (auto& kv : phone.copy) {
    char path[80];
    TEST_ASSERT_TRUE(syncstore::segmentPath(kv.first.first, kv.first.second, path, sizeof(path)));
    TEST_ASSERT_TRUE_MESSAGE(s_files.count(path) && s_files[path] == kv.second, path);
  }
  for (auto& kv : s_files)
    if (kv.first.compare(0, 6, "/data/") == 0 && kv.first.find(".csv") != std::string::npos) streams++;
  TEST_ASSERT_EQUAL_UINT32(streams, phone.copy.size());
  drop();
  run(100);
}

void setUp() {}
void tearDown() {}

static void test_a_sync_during_a_trip() {
  begin(1);
  fillCard(3, 600 * 1024);
  run(20000);
  phone.connect();
  run(15 * 60000 / 2);  // through midnight UTC, where new files start
  TEST_ASSERT_TRUE(phone.syncs >= 1);
  finish();
  TEST_ASSERT_TRUE(s_fixesSent > 440);
  TEST_ASSERT_TRUE(s_counted > 60);
}

// The day's file grows faster than a slow phone can ask: a sync must still end.
static void test_a_sync_ends_while_the_file_grows() {
  begin(2);
  run(5000);
  phone.connect();
  for (int i = 0; i < 30; i++) {
    int before = phone.syncs;
    run(5000);
    TEST_ASSERT_TRUE(phone.syncs > before);
    drop();
    run(200);
    phone.connect();
  }
  finish();
}

static void test_a_long_season_does_not_stall_recording() {
  begin(3);
  fillCard(250, 100 * 1024);
  phone.connect();
  run(240000);
  finish();
  printf("  750 files listed: at most %u fixes waited\n", (unsigned)s_mostWaiting);
  TEST_ASSERT_TRUE(s_mostWaiting <= 4);
}

static void test_start_fresh_while_recording() {
  begin(4);
  fillCard(2, 3 * 1024 * 1024);  // copying today's rows takes many seconds
  run(60000);
  phone.wantFresh = true;
  phone.freshFrom = utcNow();
  run(30000);
  phone.connect();
  run(300000);
  TEST_ASSERT_EQUAL_INT(1, phone.freshDone);
  finish();
  TEST_ASSERT_EQUAL_INT(0, countOf(",old,-", {{"live", [] {
    std::string all;
    for (auto& kv : s_files) if (kv.first.compare(0, 6, "/data/") == 0) all += kv.second;
    return all;
  }()}}));
  printf("  Start fresh with 3 MB today: at most %u fixes waited\n", (unsigned)s_mostWaiting);
}

// Drops, a failing card and Start fresh, at random.
static void test_anything_at_any_time() {
  for (uint32_t seed = 100; seed < 160; seed++) {
    begin(seed);
    fillCard(rnd(20), rnd(400) * 1024);
    for (int i = 0; i < 25; i++) {
      if (!s_up && rnd(3)) phone.connect();
      switch (rnd(8)) {
        case 0: case 1: drop(); break;
        case 2: s_cardOutUntil = s_ms + rnd(15000); break;
        case 3:
          if (!phone.wantFresh && phone.freshDone < 2) {
            phone.wantFresh = true;
            phone.freshFrom = utcNow() - rnd(30);
          }
          break;
        case 4: if (s_up) phone.send({0x05}); break;  // ABORT
      }
      run(rnd(4) ? rnd(3000) : rnd(60000));
    }
    char what[32];
    snprintf(what, sizeof(what), "seed %u", (unsigned)seed);
    Serial.println(what);
    finish();
  }
}

static void test_a_silent_phone_is_let_go() {
  begin(5);
  phone.connect();
  run(30000);
  TEST_ASSERT_TRUE(s_up);
  run(BLE_IDLE_MS + 5000);
  TEST_ASSERT_FALSE(s_up);
  finish();
}

// Once in a closed box, a restart is the only way back.
static void test_a_stuck_radio_restarts_the_logger() {
  begin(7);
  phone.connect();
  run(BLE_STUCK_MS + 10000);  // a long visit isn't being stuck
  drop();
  NimBLEAdvertising* adv = NimBLEDevice::getAdvertising();
  adv->on = false;
  adv->stuck = true;
  run(BLE_STUCK_MS - 10000);
  TEST_ASSERT_FALSE(bletx::restartDue(s_ms));
  run(20000);
  TEST_ASSERT_TRUE(bletx::restartDue(s_ms));
  bletx::s_restartAt = 0;
  adv->stuck = false;
  run(6000);
  TEST_ASSERT_TRUE(adv->isAdvertising());
  finish();
}

static void test_advertising_comes_back_by_itself() {
  begin(6);
  NimBLEDevice::getAdvertising()->on = false;
  run(BLE_ADVERT_CHECK_MS + 1000);
  TEST_ASSERT_TRUE(NimBLEDevice::getAdvertising()->isAdvertising());
  finish();
}

int main(int argc, char**) {
  Serial.on = argc > 1;
  UNITY_BEGIN();
  RUN_TEST(test_a_sync_during_a_trip);
  RUN_TEST(test_a_sync_ends_while_the_file_grows);
  RUN_TEST(test_a_long_season_does_not_stall_recording);
  RUN_TEST(test_start_fresh_while_recording);
  RUN_TEST(test_a_silent_phone_is_let_go);
  RUN_TEST(test_advertising_comes_back_by_itself);
  RUN_TEST(test_a_stuck_radio_restarts_the_logger);
  RUN_TEST(test_anything_at_any_time);
  return UNITY_END();
}
