#include "ble_transfer.h"

#include <Arduino.h>
#include <NimBLEDevice.h>
#include <SD.h>
#include <freertos/queue.h>

#include <math.h>
#include <string>
#include <vector>

#include "anglers.h"
#include "clock.h"
#include "config.h"
#include "crc32.h"
#include "datalog.h"
#include "fw_version.h"
#include "gps.h"
#include "ota.h"
#include "storage.h"
#include "syncstore.h"
#include "track_logger.h"
#include "trip_meter.h"
#include "demo.h"

namespace bletx {

// ---- Protocol constants (see docs/ble-protocol.md) ----
static const char* kServiceUuid = "1f5f0001-56c8-49fb-9d0c-055269d0a2e3";
static const char* kRxUuid = "1f5f0002-56c8-49fb-9d0c-055269d0a2e3";  // phone -> device (write)
static const char* kTxUuid = "1f5f0003-56c8-49fb-9d0c-055269d0a2e3";  // device -> phone (notify)

// v5: the data streams. The file commands of v1-v4 (LIST, GET, CONFIRM), the
// trip meter (METER, METER_RESET) and ERASE_LOGS are gone: the logger never
// deletes data, and the app works out trips for itself.
static const uint8_t kProtocolVersion = 5;

enum : uint8_t {
  CMD_HELLO = 0x01,        // [phone_id:16]
  CMD_ABORT = 0x05,
  CMD_GET_ANGLERS = 0x09,
  CMD_SET_ANGLER = 0x0A,   // v4 form, no person id
  CMD_STATUS = 0x10,
  CMD_SYNC = 0x11,
  CMD_ACK = 0x12,          // stream:u8 day:u32 end:u32 crc:u32
  CMD_FETCH = 0x13,        // streams:u8 from_day:u32 to_day:u32
  CMD_INFO = 0x14,
  CMD_SET_PERSON = 0x15,   // index:u8 count:u8 colour:u8 person_id:u16 name
  CMD_GET_HOME = 0x16,
  CMD_SET_HOME = 0x17,     // lat_e7:i32 lon_e7:i32 radius_m:u16 (radius 0 clears the home)
  CMD_GET_DEMO = 0x18,
  CMD_SET_DEMO = 0x19,     // on:u8
  CMD_START_FRESH = 0x1A,  // "FRESH" [from:u32]: archive what was logged before 'from' (UTC seconds), or everything
  CMD_GET_GPS = 0x1B,
  CMD_SET_GPS = 0x1C,      // flags:u8 (gps_config.h)
  CMD_ARCHIVES = 0x1D,     // list what Start fresh put away
  CMD_OPEN_ARCHIVE = 0x1E, // from_day:u32 to_day:u32 streams:u8 name: STATUS and SYNC then read that archive
  CMD_FW_INFO = 0x20,
  CMD_OTA_BEGIN = 0x21,    // size:u32 build:u32 flags:u8 (bit 0: allow an older build)
  CMD_OTA_DATA = 0x22,     // offset:u32 then bytes
  CMD_OTA_END = 0x23,      // the signature (DER)

  EVT_HELLO = 0x81,
  EVT_ANGLER = 0x89,       // v4 form, to a client that didn't send a phone id
  EVT_STREAM = 0x8A,       // STATUS: one per stream
  EVT_STATUS_END = 0x8B,
  EVT_SEGMENT = 0x8C,      // stream:u8 day:u32 offset:u32 length:u32
  EVT_SEGMENT_END = 0x8D,  // stream:u8 day:u32 end:u32 crc:u32
  EVT_SYNC_DONE = 0x8E,
  EVT_ACKED = 0x8F,        // stream:u8 day:u32 end:u32
  EVT_DATA = 0x90,         // offset:u32 then bytes
  EVT_FETCHED = 0x91,      // segments:u16
  EVT_INFO = 0x92,
  EVT_PERSON = 0x93,       // index count buttons colour catches:u16 person_id:u16 name
  EVT_FW_INFO = 0x94,      // build:u32 max_size:u32 slot:u8 result:u8 key:u8 then the version
  EVT_OTA_READY = 0x95,    // chunk:u16 window:u16
  EVT_OTA_ACK = 0x96,      // received:u32
  EVT_OTA_DONE = 0x97,     // none: the logger restarts into the new firmware
  EVT_HOME = 0x98,         // set:u8 lat_e7:i32 lon_e7:i32 radius_m:u16 away:u8
  EVT_DEMO = 0x99,         // on:u8
  EVT_FRESH = 0x9A,        // the archive folder's path (ASCII)
  EVT_GPS = 0x9B,          // flags sea southpan power_save quality sats (u8 each) then the chip (ASCII)
  EVT_ARCHIVE = 0x9C,      // first_day:u32 last_day:u32 total:u32 then the folder's name (ASCII)
  EVT_ARCHIVES_END = 0x9D,
  EVT_ARCHIVE_OPEN = 0x9E,
  EVT_ERROR = 0xEE,
};

enum : uint8_t {
  ERR_UNKNOWN_COMMAND = 1,
  ERR_BUSY = 4,
  ERR_SD = 5,
  ERR_READ = 6,
  ERR_CRC_MISMATCH = 7,
  ERR_BAD_LENGTH = 9,
  ERR_BAD_ANGLERS = 11,
  ERR_NO_PHONE_ID = 12,    // SYNC, ACK or FETCH before a HELLO with a phone id
  ERR_NOT_SENT = 13,       // ACK for something that isn't the piece just sent
  ERR_BAD_HOME = 14,       // SET_HOME outside the world or with a silly radius
  ERR_BAD_FRESH = 15,      // START_FRESH without the word FRESH
  ERR_BAD_GPS = 16,        // SET_GPS with SouthPAN and power save together, or an unknown flag
  ERR_NO_ARCHIVE = 17,     // OPEN_ARCHIVE for a folder that isn't there
};

// Commands are short, except OTA_DATA, which fills a write at the MTU of 247.
static const size_t kMaxCmd = 244;
static const size_t kMaxChunk = 240;          // payload bytes per DATA notification at most
static const uint32_t kMaxPiece = 64 * 1024;  // a dropped link loses at most this much of a sync
// Firmware updates: the phone keeps at most kOtaWindow bytes un-acknowledged,
// and the logger acknowledges every kOtaAckEvery bytes. The window fits in the
// command queue (kQueueLen commands of up to 239 data bytes), so nothing is dropped.
static const uint32_t kOtaWindow = 4096;
static const uint32_t kOtaAckEvery = 2048;
static const size_t kQueueLen = 24;
static const uint32_t kRestartDelayMs = 1500;  // after OTA_DONE, time for it to reach the phone

struct Cmd {
  uint8_t len;
  uint8_t data[kMaxCmd];
};

// ---- State shared with NimBLE callbacks (host task) ----
static QueueHandle_t s_cmdQueue = nullptr;
static volatile bool s_connected = false;
static volatile uint16_t s_connHandle = BLE_HS_CONN_HANDLE_NONE;
static volatile uint16_t s_mtu = 23;

// ---- Main-task state ----
static bool s_initialised = false;
static NimBLEServer* s_server = nullptr;
static NimBLECharacteristic* s_tx = nullptr;
static Status s_status;
static bool s_v5Client = false;  // sent HELLO with a phone id
static uint32_t s_otaAcked = 0;   // bytes of the update acknowledged to the phone
static uint32_t s_restartAt = 0;  // millis() to restart into new firmware; 0 = not due

// The sync walks this list (built at the first SYNC of a connection).
static std::vector<syncstore::Segment> s_segments;
static size_t s_cursor = 0;
static bool s_haveList = false;
static uint32_t s_unread = 0;  // files and folders with data for this phone that couldn't be read

// The piece being sent.
static File s_file;
static uint8_t s_pieceStream = 0;
static uint32_t s_pieceDay = 0;
static uint32_t s_pieceStart = 0, s_pieceLen = 0, s_pieceSent = 0;
static uint32_t s_crc = 0;
static uint8_t s_pending[5 + kMaxChunk];  // a chunk waiting for a free notify buffer
static size_t s_pendingLen = 0;
static uint32_t s_pendingBytes = 0;

// The last piece sent in full, which the phone's ACK must match.
static bool s_haveDone = false;
static uint8_t s_doneStream = 0;
static uint32_t s_doneDay = 0, s_doneEnd = 0, s_doneCrc = 0;

class ServerCallbacks : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer*, NimBLEConnInfo& info) override {
    s_connHandle = info.getConnHandle();
    s_mtu = info.getMTU();
    s_connected = true;
  }
  void onDisconnect(NimBLEServer*, NimBLEConnInfo&, int) override {
    s_connected = false;
    s_connHandle = BLE_HS_CONN_HANDLE_NONE;
    // NimBLE restarts advertising itself (advertiseOnDisconnect defaults to on).
  }
  void onMTUChange(uint16_t mtu, NimBLEConnInfo&) override { s_mtu = mtu; }
};

class RxCallbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* c, NimBLEConnInfo&) override {
    const NimBLEAttValue& v = c->getValue();
    Cmd cmd;
    cmd.len = (uint8_t)(v.size() < kMaxCmd ? v.size() : kMaxCmd);
    memcpy(cmd.data, v.data(), cmd.len);
    xQueueSend(s_cmdQueue, &cmd, 0);  // drop if the main task is far behind
  }
};

// ---- Helpers ----

static void put16(uint8_t* p, uint32_t v) {
  if (v > 0xFFFF) v = 0xFFFF;
  p[0] = v & 0xFF;
  p[1] = v >> 8;
}

static void put32(uint8_t* p, uint32_t v) {
  p[0] = v;
  p[1] = v >> 8;
  p[2] = v >> 16;
  p[3] = v >> 24;
}

static uint16_t get16(const uint8_t* p) { return (uint16_t)(p[0] | (p[1] << 8)); }

static uint32_t get32(const uint8_t* p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

// Sends an event, retrying briefly if NimBLE is out of buffers.
static bool sendEvent(const uint8_t* data, size_t len) {
  if (!s_connected || !s_tx) return false;
  for (int i = 0; i < 50; i++) {
    if (s_tx->notify(data, len, s_connHandle)) return true;
    if (!s_connected) return false;
    delay(2);
  }
  Serial.println("[ble] notify failed");
  return false;
}

static void sendError(uint8_t code, const char* text) {
  uint8_t buf[64];
  buf[0] = EVT_ERROR;
  buf[1] = code;
  size_t n = strnlen(text, sizeof(buf) - 2);
  memcpy(buf + 2, text, n);
  sendEvent(buf, n + 2);
  Serial.printf("[ble] error %u: %s\n", code, text);
}

static void closePiece() {
  if (s_file) s_file.close();
  s_status.sending = false;
  s_pendingLen = 0;
  s_pendingBytes = 0;
}

static size_t chunkSize() {
  // ATT notification payload is MTU - 3; DATA adds 5 bytes of header.
  int c = (int)s_mtu - 3 - 5;
  if (c < 1) c = 1;
  return (size_t)c < kMaxChunk ? (size_t)c : kMaxChunk;
}

// "track 30 Nov" or "events undated", for the screen.
static void describe(uint8_t stream, uint32_t day, char* out, size_t len) {
  static const char* kMonths[] = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
  const char* name = datalog::name((datalog::Stream)stream);
  uint32_t m = (day / 100) % 100;
  if (day == 0 || m < 1 || m > 12) snprintf(out, len, "%s undated", name);
  else snprintf(out, len, "%s %lu %s", name, (unsigned long)(day % 100), kMonths[m - 1]);
}

// Bytes on the card that the phone hasn't acknowledged, over 's_segments'.
static int32_t bytesLeft() {
  uint64_t left = 0;
  for (const auto& s : s_segments) {
    uint32_t a = syncstore::acked(s.stream, s.day);
    if (s.size > a) left += s.size - a;
  }
  return left > 0x7FFFFFFF ? 0x7FFFFFFF : (int32_t)left;
}

static bool refreshList() {
  if (!storage::ensureMounted(millis())) return false;
  if (!syncstore::listSegments(s_segments, s_unread)) return false;
  s_cursor = 0;
  s_haveList = true;
  s_status.bytesLeft = syncstore::haveClient() ? bytesLeft() : -1;
  s_status.progress.start(s_status.bytesLeft > 0 ? s_status.bytesLeft : 0);
  return true;
}

// ---- Command handlers ----

// HELLO [phone_id:16] -> HELLO version:u8 chunk:u16 boot:u32 clock_set:u8
static uint8_t s_phoneId[16] = {0};  // from the last HELLO, to reopen its upload log after START_FRESH

static void handleHello(const uint8_t* arg, size_t len) {
  uint8_t id[16] = {0};
  if (len >= 16) memcpy(id, arg, 16);
  memcpy(s_phoneId, id, 16);
  closePiece();
  s_haveDone = false;
  s_haveList = false;
  s_v5Client = false;
  if (!syncstore::openClient(id)) return sendError(ERR_SD, "SD card not available");
  s_v5Client = syncstore::haveClient();
  uint8_t buf[9];
  buf[0] = EVT_HELLO;
  buf[1] = kProtocolVersion;
  put16(buf + 2, (uint16_t)chunkSize());
  put32(buf + 4, datalog::bootId());
  buf[8] = clk::isSet() ? 1 : 0;
  sendEvent(buf, sizeof(buf));
}

// STATUS -> one STREAM per stream, then STATUS_END.
// STREAM: stream:u8 first_day:u32 last_day:u32 segments:u16 total:u32 unsynced:u32 (20 bytes)
static void handleStatus() {
  if (!refreshList()) return sendError(ERR_SD, "SD card not available");
  for (uint8_t st = 0; st < datalog::kStreamCount; st++) {
    uint32_t first = 0, last = 0, count = 0;
    uint64_t total = 0, unsynced = 0;
    for (const auto& s : s_segments) {
      if (s.stream != st) continue;
      if (s.day && (!first || s.day < first)) first = s.day;
      if (s.day > last) last = s.day;
      count++;
      total += s.size;
      uint32_t a = syncstore::acked(s.stream, s.day);
      if (s.size > a) unsynced += s.size - a;
    }
    uint8_t buf[20];
    buf[0] = EVT_STREAM;
    buf[1] = st;
    put32(buf + 2, first);
    put32(buf + 6, last);
    put16(buf + 10, count);
    put32(buf + 12, total > 0xFFFFFFFF ? 0xFFFFFFFF : (uint32_t)total);
    put32(buf + 16, unsynced > 0xFFFFFFFF ? 0xFFFFFFFF : (uint32_t)unsynced);
    sendEvent(buf, sizeof(buf));
  }
  uint8_t end[1] = {EVT_STATUS_END};
  sendEvent(end, sizeof(end));
}

// SYNC -> the next piece the phone doesn't have (SEGMENT, DATA..., SEGMENT_END),
// or SYNC_DONE when it has everything.
static void handleSync() {
  if (!syncstore::haveClient()) return sendError(ERR_NO_PHONE_ID, "Send HELLO with a phone id first");
  if (!s_haveList && !refreshList()) return sendError(ERR_SD, "SD card not available");
  while (s_cursor < s_segments.size()) {
    syncstore::Segment& seg = s_segments[s_cursor];
    uint32_t from = syncstore::acked(seg.stream, seg.day);
    char path[80];
    if (!syncstore::segmentPath(seg.stream, seg.day, path, sizeof(path))) {
      s_cursor++;
      continue;
    }
    File f = SD.open(path, FILE_READ);
    if (!f) {
      // Skipped, so the rest still comes, but the phone is told (SYNC_DONE).
      if (seg.size > from) {
        s_unread++;
        Serial.printf("[ble] couldn't open %s\n", path);
      }
      s_cursor++;
      continue;
    }
    uint32_t size = f.size();  // may have grown since the list was made (power rows)
    if (size <= from) {
      f.close();
      s_cursor++;
      continue;
    }
    if (from > 0 && !f.seek(from)) {
      f.close();
      storage::markFailed();
      return sendError(ERR_READ, "Read failed");
    }
    if (size > seg.size) {
      s_status.progress.grew(size - seg.size);
      seg.size = size;
    }
    uint32_t len = size - from;
    if (len > kMaxPiece) len = kMaxPiece;  // the rest comes at the next SYNC
    s_file = f;
    s_pieceStream = seg.stream;
    s_pieceDay = seg.day;
    s_pieceStart = from;
    s_pieceLen = len;
    s_pieceSent = 0;
    s_crc = 0;
    s_pendingLen = 0;
    s_status.sending = true;
    s_status.progress.pieceStarted();
    describe(seg.stream, seg.day, s_status.segment, sizeof(s_status.segment));
    snprintf(s_status.lastMsg, sizeof(s_status.lastMsg), "Syncing");
    uint8_t buf[14];
    buf[0] = EVT_SEGMENT;
    buf[1] = seg.stream;
    put32(buf + 2, seg.day);
    put32(buf + 6, from);
    put32(buf + 10, len);
    sendEvent(buf, sizeof(buf));
    return;
  }
  s_haveList = false;  // a later SYNC looks again, for anything logged since
  s_status.bytesLeft = 0;
  snprintf(s_status.lastMsg, sizeof(s_status.lastMsg), s_unread ? "Some files unreadable" : "Up to date");
  uint8_t done[2] = {EVT_SYNC_DONE, (uint8_t)(s_unread < 255 ? s_unread : 255)};
  sendEvent(done, sizeof(done));
}

// ACK stream:u8 day:u32 end:u32 crc:u32 -> ACKED, after recording it in the upload log.
static void handleAck(const uint8_t* arg, size_t len) {
  if (len < 13) return sendError(ERR_BAD_LENGTH, "ACK needs stream, day, end, crc");
  if (!syncstore::haveClient()) return sendError(ERR_NO_PHONE_ID, "Send HELLO with a phone id first");
  uint8_t stream = arg[0];
  uint32_t day = get32(arg + 1), end = get32(arg + 5), crc = get32(arg + 9);
  // Only the piece just sent can be acknowledged; its CRC covers exactly what was sent.
  if (!s_haveDone || stream != s_doneStream || day != s_doneDay || end != s_doneEnd)
    return sendError(ERR_NOT_SENT, "That isn't the piece just sent");
  if (crc != s_doneCrc) return sendError(ERR_CRC_MISMATCH, "CRC doesn't match; send SYNC again");
  if (!syncstore::recordAck(stream, day, end)) return sendError(ERR_SD, "Couldn't save the upload log");
  s_haveDone = false;
  s_status.progress.pieceAcked();
  if (s_status.bytesLeft > 0) s_status.bytesLeft = bytesLeft();
  uint8_t buf[10];
  buf[0] = EVT_ACKED;
  buf[1] = stream;
  put32(buf + 2, day);
  put32(buf + 6, end);
  sendEvent(buf, 10);
}

// FETCH streams:u8 from_day:u32 to_day:u32 -> FETCHED segments:u16. The next
// SYNC sends those days again from the start.
static void handleFetch(const uint8_t* arg, size_t len) {
  if (len < 9) return sendError(ERR_BAD_LENGTH, "FETCH needs streams, from, to");
  if (!syncstore::haveClient()) return sendError(ERR_NO_PHONE_ID, "Send HELLO with a phone id first");
  int n = syncstore::forget(arg[0], get32(arg + 1), get32(arg + 5));
  if (n < 0) return sendError(ERR_SD, "Couldn't save the upload log");
  s_haveList = false;
  s_haveDone = false;
  uint8_t buf[3];
  buf[0] = EVT_FETCHED;
  put16(buf + 1, (uint32_t)n);
  sendEvent(buf, sizeof(buf));
}

// INFO -> card_mb:u32 free_mb:u32 boot:u32 buttons:u8 then the firmware version (ASCII).
static void handleInfo() {
  uint8_t buf[14 + 24];
  buf[0] = EVT_INFO;
  uint64_t total = storage::totalBytes(), used = storage::usedBytes();
  put32(buf + 1, (uint32_t)(total >> 20));
  put32(buf + 5, (uint32_t)((total - used) >> 20));
  put32(buf + 9, datalog::bootId());
  buf[13] = (uint8_t)anglers::buttons();
  const char* fw = FW_VERSION;
  size_t n = strlen(fw);
  if (n > 24) n = 24;
  memcpy(buf + 14, fw, n);
  sendEvent(buf, 14 + n);
}

// ---- Home geofence (trip_meter.h) ----

static void sendHome() {
  bool set;
  double lat, lon;
  uint16_t r;
  trip::home(set, lat, lon, r);
  uint8_t buf[13];
  buf[0] = EVT_HOME;
  buf[1] = set ? 1 : 0;
  put32(buf + 2, (uint32_t)(int32_t)lround(lat * 1e7));
  put32(buf + 6, (uint32_t)(int32_t)lround(lon * 1e7));
  put16(buf + 10, r);
  buf[12] = set && !trip::atHome() ? 1 : 0;
  sendEvent(buf, sizeof(buf));
}

static void handleSetHome(const uint8_t* arg, size_t len) {
  if (len < 10) return sendError(ERR_BAD_LENGTH, "SET_HOME needs lat, lon, radius");
  double lat = (int32_t)get32(arg) / 1e7, lon = (int32_t)get32(arg + 4) / 1e7;
  uint16_t r = get16(arg + 8);
  if (r == 0) {
    trip::setHome(false, 0, 0, 0);
  } else {
    if (lat < -90 || lat > 90 || lon < -180 || lon > 180 || r < 20 || r > 5000)
      return sendError(ERR_BAD_HOME, "Home must be a real place, radius 20-5000 m");
    trip::setHome(true, lat, lon, r);
  }
  tracklog::logHome(millis());
  Serial.printf("[ble] home %s\n", r ? "set" : "cleared");
  sendHome();
}

// ---- Demo mode (demo.h) ----

static void sendDemo() {
  uint8_t buf[2] = {EVT_DEMO, (uint8_t)(demo::on() ? 1 : 0)};
  sendEvent(buf, sizeof(buf));
}

static void handleSetDemo(const uint8_t* arg, size_t len) {
  if (len < 1) return sendError(ERR_BAD_LENGTH, "SET_DEMO needs on");
  demo::set(arg[0] != 0);
  Serial.printf("[ble] demo mode %s\n", demo::on() ? "on" : "off");
  sendDemo();
}

// ---- The GPS module's features (gps_config.h) ----

static void sendGps() {
  const gpscfg::Configurator& c = gpsrx::config();
  bool waiting = gpsrx::powered() && c.sea() == gpscfg::State::Unknown;  // set, but not started on yet
  auto state = [waiting](gpscfg::State s) { return (uint8_t)(waiting ? gpscfg::State::Checking : s); };
  uint8_t buf[20] = {EVT_GPS,
                     gpsrx::features(),
                     state(c.sea()),
                     state(c.southPan()),
                     state(c.powerSave()),
                     gpsrx::fixQuality(),
                     (uint8_t)gpsrx::parser().satellitesStats.nrSatsTracked()};
  size_t n = strlen(c.hardware());
  if (n > sizeof(buf) - 7) n = sizeof(buf) - 7;
  memcpy(buf + 7, c.hardware(), n);
  sendEvent(buf, 7 + n);
}

// Answers straight away; the phone asks again (GET_GPS) until nothing is "checking".
static void handleSetGps(const uint8_t* arg, size_t len) {
  if (len < 1) return sendError(ERR_BAD_LENGTH, "SET_GPS needs flags");
  if (!gpsrx::setFeatures(arg[0])) return sendError(ERR_BAD_GPS, "SouthPAN or power save, not both");
  Serial.printf("[ble] GPS features %u\n", arg[0]);
  sendGps();
}

// ---- Start fresh (storage::archiveLogs) ----

// START_FRESH "FRESH" [from:u32]: every log from before 'from' (UTC seconds; every
// log so far without it) moves to an archive folder on the card, so it doesn't
// sync or show again. The trip starts from zero, unless it began after that
// moment. The anglers, home and settings stay. The word guards against a stray
// byte doing this.
static void handleStartFresh(const uint8_t* arg, size_t len) {
  if (len < 5 || memcmp(arg, "FRESH", 5) != 0) return sendError(ERR_BAD_FRESH, "START_FRESH needs FRESH");
  if (!storage::ensureMounted(millis())) return sendError(ERR_SD, "SD card not available");
  closePiece();
  datalog::endBulk();
  syncstore::closeClient();  // its upload log moves with /data
  char path[48];
  time_t from = len >= 9 ? (time_t)get32(arg + 5) : 0;
  bool ok = storage::archiveLogs(datalog::bootId(), from, path, sizeof(path));
  syncstore::openClient(s_phoneId);  // a new, empty upload log
  s_haveDone = false;
  s_haveList = false;
  if (!ok) return sendError(ERR_SD, "Couldn't move the logs");
  if (from == 0 || trip::meter().startUtc < from) trip::restart(millis());
  tracklog::logHome(millis());  // the new data starts with where home is
  Serial.printf("[ble] started fresh: old logs in %s\n", path);
  uint8_t buf[1 + sizeof(path)];
  buf[0] = EVT_FRESH;
  size_t n = strlen(path);
  memcpy(buf + 1, path, n);
  sendEvent(buf, 1 + n);
}

// ---- Bringing back what Start fresh put away ----

// ARCHIVES -> one ARCHIVE per folder with streams in it, then ARCHIVES_END. The
// days are the track's.
static void handleArchives() {
  if (!storage::ensureMounted(millis())) return sendError(ERR_SD, "SD card not available");
  std::vector<std::string> names;
  storage::listEntries("/archive", [&](const char* name, size_t, bool isDir) {
    if (isDir) names.emplace_back(name);
  });
  s_haveList = false;
  s_haveDone = false;
  for (const std::string& name : names) {
    if (!syncstore::openArchive(name.c_str(), 0, UINT32_MAX, 0xFF)) continue;
    std::vector<syncstore::Segment> segs;
    uint32_t unread = 0;
    if (!syncstore::listSegments(segs, unread)) continue;
    uint32_t first = 0, last = 0;
    uint64_t total = 0;
    for (const auto& s : segs) {
      total += s.size;
      if (s.stream != datalog::Track || !s.day) continue;
      if (!first || s.day < first) first = s.day;
      if (s.day > last) last = s.day;
    }
    uint8_t buf[13 + 24];
    buf[0] = EVT_ARCHIVE;
    put32(buf + 1, first);
    put32(buf + 5, last);
    put32(buf + 9, total > 0xFFFFFFFF ? 0xFFFFFFFF : (uint32_t)total);
    memcpy(buf + 13, name.data(), name.size());  // openArchive takes at most 24 characters
    sendEvent(buf, 13 + name.size());
  }
  if (!syncstore::openClient(s_phoneId)) return sendError(ERR_SD, "SD card not available");
  uint8_t end[1] = {EVT_ARCHIVES_END};
  sendEvent(end, sizeof(end));
}

// OPEN_ARCHIVE from_day:u32 to_day:u32 streams:u8 name -> ARCHIVE_OPEN. Until the next
// HELLO, STATUS, SYNC and ACK are about that archive. Nothing in it changes.
static void handleOpenArchive(const uint8_t* arg, size_t len) {
  if (len < 10) return sendError(ERR_BAD_LENGTH, "OPEN_ARCHIVE needs from, to, streams, name");
  char name[25];
  size_t n = len - 9;
  if (n >= sizeof(name)) return sendError(ERR_NO_ARCHIVE, "No such archive");
  memcpy(name, arg + 9, n);
  name[n] = 0;
  if (!syncstore::openArchive(name, get32(arg), get32(arg + 4), arg[8])) return sendError(ERR_NO_ARCHIVE, "No such archive");
  s_haveList = false;
  s_haveDone = false;
  Serial.printf("[ble] reading archive %s, %lu to %lu\n", name, (unsigned long)get32(arg), (unsigned long)get32(arg + 4));
  uint8_t buf[1] = {EVT_ARCHIVE_OPEN};
  sendEvent(buf, sizeof(buf));
}

// ---- Anglers ----

static bool s_anglersChanged = false;
// SET_ANGLER / SET_PERSON messages collect here until the last one arrives.
static anglers::Angler s_staged[MAX_ANGLERS];
static int s_stagedCount = 0;  // the set's size; 0 = nothing staged
static int s_stagedNext = 0;   // the index expected next

// To a v5 client, PERSON: index count buttons colour catches:u16 person_id:u16 name.
// To a v4 client, ANGLER: the same without the person id.
static void sendAnglers() {
  const trip::Meter& m = trip::meter();
  int n = anglers::count();
  for (int i = 0; i < n; i++) {
    const anglers::Angler& a = anglers::get(i);
    uint8_t buf[9 + ANGLER_NAME_MAX];
    buf[0] = s_v5Client ? EVT_PERSON : EVT_ANGLER;
    buf[1] = (uint8_t)i;
    buf[2] = (uint8_t)n;
    buf[3] = (uint8_t)anglers::buttons();
    buf[4] = a.colour;
    put16(buf + 5, m.catches[i]);
    size_t at = 7;
    if (s_v5Client) {
      put16(buf + 7, a.id);
      at = 9;
    }
    size_t len = strlen(a.name);
    memcpy(buf + at, a.name, len);
    sendEvent(buf, at + len);
  }
}

// SET_ANGLER index count colour name, or SET_PERSON index count colour person_id:u16 name.
// Send index 0 to count-1 in order; the last one applies the whole set, then
// the logger sends every angler back. Nothing changes until then, or if any part is bad.
static void handleSetAngler(const uint8_t* arg, size_t len, bool withId) {
  size_t head = withId ? 5 : 3;
  if (len < head + 1) return sendError(ERR_BAD_LENGTH, "Needs index, count, colour, (id,) name");
  if (s_status.sending) return sendError(ERR_BUSY, "Busy sending");
  int index = arg[0], count = arg[1], colour = arg[2];
  uint16_t id = withId ? get16(arg + 3) : 0;
  const char* name = (const char*)(arg + head);
  size_t nameLen = len - head;
  if (index == 0) {
    s_stagedCount = count;
    s_stagedNext = 0;
  }
  if (count < 1 || count > MAX_ANGLERS || count != s_stagedCount || index != s_stagedNext) {
    s_stagedCount = 0;
    return sendError(ERR_BAD_ANGLERS, "Anglers out of order; start again at 0");
  }
  if (!anglers::validName(name, nameLen) || colour >= anglers::kColourCount) {
    s_stagedCount = 0;
    char why[40];
    snprintf(why, sizeof(why), "Bad name or colour for angler %d", index + 1);
    return sendError(ERR_BAD_ANGLERS, why);
  }
  s_staged[index].id = id;  // 0: the logger keeps a person's id by name, or assigns a new one
  memcpy(s_staged[index].name, name, nameLen);
  s_staged[index].name[nameLen] = 0;
  s_staged[index].colour = (uint8_t)colour;
  s_stagedNext++;
  if (s_stagedNext < s_stagedCount) return;  // more to come

  int n = s_stagedCount;
  s_stagedCount = 0;
  char why[48];
  anglers::SetResult r = anglers::set(s_staged, n, why, sizeof(why));
  if (r == anglers::SetResult::Invalid) return sendError(ERR_BAD_ANGLERS, why);
  if (r == anglers::SetResult::SaveFailed) return sendError(ERR_SD, why);
  s_anglersChanged = true;
  snprintf(s_status.lastMsg, sizeof(s_status.lastMsg), "Anglers set");
  sendAnglers();
}

bool anglersChanged() {
  bool c = s_anglersChanged;
  s_anglersChanged = false;
  return c;
}

// ---- Firmware updates (docs/ble-protocol.md, "Firmware updates") ----

static FwStatus s_fw;

// The update ended without installing (an error, cancelled, disconnected).
static void fwEnded(const char* msg) {
  if (s_fw.phase != FwStatus::Receiving) return;
  s_fw.phase = FwStatus::Failed;
  s_fw.endedMs = millis();
  snprintf(s_fw.msg, sizeof(s_fw.msg), "%s", msg);
}

static void otaError(ota::Error e) {
  snprintf(s_status.lastMsg, sizeof(s_status.lastMsg), "%s", ota::errorText(e));
  fwEnded(ota::errorText(e));
  sendError(e, ota::errorText(e));
}

// FW_INFO -> build:u32 max_size:u32 slot:u8 result:u8 key:u8 then the firmware version (ASCII).
static void handleFwInfo() {
  uint8_t buf[12 + 24];
  buf[0] = EVT_FW_INFO;
  put32(buf + 1, ota::runningBuild());
  put32(buf + 5, ota::maxSize());
  buf[9] = ota::runningSlot();
  buf[10] = ota::lastResult();
  buf[11] = ota::keyReady() ? 1 : 0;
  const char* fw = FW_VERSION;
  size_t n = strlen(fw);
  if (n > 24) n = 24;
  memcpy(buf + 12, fw, n);
  sendEvent(buf, 12 + n);
}

static void handleOtaBegin(const uint8_t* arg, size_t len) {
  if (len < 9) return sendError(ERR_BAD_LENGTH, "Message too short");
  ota::Error e = ota::begin(get32(arg), get32(arg + 4), (arg[8] & 1) != 0);
  if (e != ota::OK) return otaError(e);
  s_otaAcked = 0;
  snprintf(s_status.lastMsg, sizeof(s_status.lastMsg), "Updating firmware");
  s_fw = FwStatus();
  s_fw.phase = FwStatus::Receiving;
  s_fw.toBuild = ota::incomingBuild();
  s_fw.size = ota::size();
  uint8_t buf[5];
  buf[0] = EVT_OTA_READY;
  // Data bytes per OTA_DATA: a write is MTU - 3 bytes, and OTA_DATA's header is 5.
  int chunk = (int)s_mtu - 3 - 5;
  if (chunk < 1) chunk = 1;
  if (chunk > (int)kMaxCmd - 5) chunk = (int)kMaxCmd - 5;
  put16(buf + 1, (uint16_t)chunk);
  put16(buf + 3, (uint16_t)kOtaWindow);
  sendEvent(buf, sizeof(buf));
}

static void sendOtaAck() {
  s_otaAcked = ota::received();
  uint8_t buf[5];
  buf[0] = EVT_OTA_ACK;
  put32(buf + 1, s_otaAcked);
  sendEvent(buf, sizeof(buf));
}

static void handleOtaData(const uint8_t* arg, size_t len) {
  if (len < 4) return sendError(ERR_BAD_LENGTH, "Message too short");
  ota::Error e = ota::write(get32(arg), arg + 4, len - 4);
  if (e != ota::OK) {
    ota::abort();
    return otaError(e);
  }
  uint32_t got = ota::received();
  s_fw.received = got;
  if (got - s_otaAcked >= kOtaAckEvery || got == ota::size()) {
    sendOtaAck();
    snprintf(s_status.lastMsg, sizeof(s_status.lastMsg), "Updating firmware %lu%%",
             (unsigned long)((uint64_t)got * 100 / ota::size()));
  }
}

static void handleOtaEnd(const uint8_t* arg, size_t len) {
  ota::Error e = ota::finish(arg, len);
  if (e != ota::OK) return otaError(e);
  snprintf(s_status.lastMsg, sizeof(s_status.lastMsg), "Restarting into new firmware");
  s_fw.phase = FwStatus::Installed;
  s_fw.received = s_fw.size;
  s_fw.endedMs = millis();
  snprintf(s_fw.msg, sizeof(s_fw.msg), "Installed. Restarting");
  uint8_t done[1] = {EVT_OTA_DONE};
  sendEvent(done, sizeof(done));
  s_restartAt = millis() + kRestartDelayMs;
  if (s_restartAt == 0) s_restartAt = 1;
}

static void handleCommand(const Cmd& c) {
  if (c.len == 0) return;
  const uint8_t* arg = c.data + 1;
  size_t argLen = c.len - 1;
  uint8_t op = c.data[0];
  // While a piece is streaming, only ABORT, INFO and GET_ANGLERS are taken.
  if (s_status.sending && op != CMD_ABORT && op != CMD_INFO && op != CMD_GET_ANGLERS)
    return sendError(ERR_BUSY, "Busy sending");
  // While an update is coming in, only its own commands, ABORT and FW_INFO.
  if (ota::active() && op != CMD_OTA_DATA && op != CMD_OTA_END && op != CMD_ABORT && op != CMD_FW_INFO &&
      op != CMD_OTA_BEGIN)
    return sendError(ERR_BUSY, "Busy updating firmware");
  if (s_restartAt) return;  // restarting into new firmware: ignore everything
  switch (op) {
    case CMD_HELLO:
      return handleHello(arg, argLen);
    case CMD_STATUS:
      return handleStatus();
    case CMD_SYNC:
      return handleSync();
    case CMD_ACK:
      return handleAck(arg, argLen);
    case CMD_FETCH:
      return handleFetch(arg, argLen);
    case CMD_INFO:
      return handleInfo();
    case CMD_GET_ANGLERS:
      return sendAnglers();
    case CMD_SET_ANGLER:
      return handleSetAngler(arg, argLen, false);
    case CMD_SET_PERSON:
      return handleSetAngler(arg, argLen, true);
    case CMD_GET_HOME:
      return sendHome();
    case CMD_GET_DEMO:
      return sendDemo();
    case CMD_SET_DEMO:
      return handleSetDemo(arg, argLen);
    case CMD_GET_GPS:
      return sendGps();
    case CMD_SET_GPS:
      return handleSetGps(arg, argLen);
    case CMD_START_FRESH:
      return handleStartFresh(arg, argLen);
    case CMD_ARCHIVES:
      return handleArchives();
    case CMD_OPEN_ARCHIVE:
      return handleOpenArchive(arg, argLen);
    case CMD_SET_HOME:
      return handleSetHome(arg, argLen);
    case CMD_FW_INFO:
      return handleFwInfo();
    case CMD_OTA_BEGIN:
      return handleOtaBegin(arg, argLen);
    case CMD_OTA_DATA:
      return handleOtaData(arg, argLen);
    case CMD_OTA_END:
      return handleOtaEnd(arg, argLen);
    case CMD_ABORT:
      if (s_status.sending) {
        closePiece();
        snprintf(s_status.lastMsg, sizeof(s_status.lastMsg), "Cancelled");
      }
      if (ota::active()) {
        ota::abort();
        snprintf(s_status.lastMsg, sizeof(s_status.lastMsg), "Update cancelled");
        fwEnded("Cancelled on the phone");
      }
      return;
    default:
      return sendError(ERR_UNKNOWN_COMMAND, "Unknown command");
  }
}

// Sends the piece's DATA in chunks, then SEGMENT_END.
static void pumpTransfer() {
  if (!s_status.sending) return;
  for (int burst = 0; burst < 16; burst++) {
    if (s_pendingLen == 0) {
      if (s_pieceSent >= s_pieceLen) break;
      size_t want = chunkSize();
      if (want > s_pieceLen - s_pieceSent) want = s_pieceLen - s_pieceSent;
      s_pending[0] = EVT_DATA;
      put32(s_pending + 1, s_pieceStart + s_pieceSent);
      int n = s_file.read(s_pending + 5, want);
      if (n <= 0) {
        closePiece();
        storage::markFailed();
        snprintf(s_status.lastMsg, sizeof(s_status.lastMsg), "Read error");
        return sendError(ERR_READ, "Read failed");
      }
      s_crc = crc32Update(s_crc, s_pending + 5, n);
      s_pendingLen = 5 + n;
      s_pendingBytes = n;
    }
    if (!s_tx->notify(s_pending, s_pendingLen, s_connHandle)) return;  // out of buffers; retry next pass
    s_pieceSent += s_pendingBytes;
    s_status.progress.pieceSent(s_pendingBytes);
    s_pendingLen = 0;
  }

  if (s_pendingLen == 0 && s_pieceSent >= s_pieceLen) {
    uint32_t end = s_pieceStart + s_pieceLen;
    uint8_t buf[14];
    buf[0] = EVT_SEGMENT_END;
    buf[1] = s_pieceStream;
    put32(buf + 2, s_pieceDay);
    put32(buf + 6, end);
    put32(buf + 10, s_crc);
    s_haveDone = true;
    s_doneStream = s_pieceStream;
    s_doneDay = s_pieceDay;
    s_doneEnd = end;
    s_doneCrc = s_crc;
    closePiece();
    Serial.printf("[ble] sent %s to %lu, crc %08lx\n", s_status.segment, (unsigned long)end, (unsigned long)s_crc);
    sendEvent(buf, sizeof(buf));
  }
}

// ---- Public ----

static void initBle() {
  s_cmdQueue = xQueueCreate(kQueueLen, sizeof(Cmd));
  NimBLEDevice::init(BLE_DEVICE_NAME);
  NimBLEDevice::setMTU(247);  // a 240-byte chunk + headers fits; Android accepts this
  s_server = NimBLEDevice::createServer();
  s_server->setCallbacks(new ServerCallbacks());
  s_server->advertiseOnDisconnect(true);

  NimBLEService* svc = s_server->createService(kServiceUuid);
  NimBLECharacteristic* rx =
      svc->createCharacteristic(kRxUuid, NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_NR, kMaxCmd);
  rx->setCallbacks(new RxCallbacks());
  s_tx = svc->createCharacteristic(kTxUuid, NIMBLE_PROPERTY::NOTIFY, 5 + kMaxChunk);
  // NimBLE 2.x starts the GATT server (and its services) when advertising starts.

  // Bench test build: a signal once a second (0.625 ms units), not NimBLE's 30-60 ms.
  NimBLEDevice::getAdvertising()->setMinInterval(1600);
  NimBLEDevice::getAdvertising()->setMaxInterval(1600);
  s_initialised = true;
}

static void endSession() {
  closePiece();
  if (ota::active()) {
    ota::abort();
    snprintf(s_status.lastMsg, sizeof(s_status.lastMsg), "Update stopped: disconnected");
    fwEnded("Stopped: the phone disconnected");
  }
  syncstore::closeClient();
  s_v5Client = false;
  s_haveList = false;
  s_haveDone = false;
  s_status.bytesLeft = -1;
}

// Test build: 'bench' signals under another name and no service, so Catch Log, which
// connects to any logger it sees, leaves it alone while its power is being measured.
static void setAdvert(bool bench) {
  NimBLEAdvertising* adv = NimBLEDevice::getAdvertising();
  NimBLEAdvertisementData advData;
  advData.setFlags(BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP);
  // 128-bit UUID in the advert (so the app can filter on it), name in the scan response.
  advData.setCompleteServices(NimBLEUUID(bench ? "1f5f00ff-56c8-49fb-9d0c-055269d0a2e3" : kServiceUuid));
  NimBLEAdvertisementData scanData;
  scanData.setName(bench ? "Power test" : BLE_DEVICE_NAME);
  adv->setAdvertisementData(advData);
  adv->setScanResponseData(scanData);
  adv->enableScanResponse(true);
}

void start(bool bench) {
  if (!s_initialised) initBle();
  if (NimBLEDevice::getAdvertising()->isAdvertising()) NimBLEDevice::stopAdvertising();
  setAdvert(bench);
  if (!NimBLEDevice::getAdvertising()->isAdvertising()) NimBLEDevice::startAdvertising();
  s_status.advertising = true;
  Serial.println("[ble] advertising");
}

void stop() {
  if (!s_initialised) return;
  endSession();
  s_server->advertiseOnDisconnect(false);
  NimBLEDevice::stopAdvertising();
  if (s_connected) s_server->disconnect(s_connHandle);
  s_server->advertiseOnDisconnect(true);
  xQueueReset(s_cmdQueue);
  s_status.advertising = false;
  s_status.connected = false;
  Serial.println("[ble] stopped");
}

extern "C" volatile uint32_t g_ble_rests;  // counted in the rebuilt bt.c (bench test build)

void loop(uint32_t) {
  if (!s_initialised) return;
  static uint32_t s_saidAt = 0, s_rests = 0;
  if (millis() - s_saidAt >= 10000) {
    Serial.printf("[test] the radio rested %lu times in the last 10 s\n", (unsigned long)(g_ble_rests - s_rests));
    s_rests = g_ble_rests;
    s_saidAt = millis();
  }
  bool wasConnected = s_status.connected;
  s_status.connected = s_connected;
  if (wasConnected && !s_connected) {
    if (s_status.sending) snprintf(s_status.lastMsg, sizeof(s_status.lastMsg), "Disconnected mid-sync");
    endSession();
    xQueueReset(s_cmdQueue);
    Serial.println("[ble] phone disconnected");
  } else if (!wasConnected && s_connected) {
    Serial.println("[ble] phone connected");
  }
  if (!s_connected) return;

  Cmd c;
  while (xQueueReceive(s_cmdQueue, &c, 0) == pdTRUE) handleCommand(c);
  pumpTransfer();
}

bool restartDue(uint32_t nowMs) { return s_restartAt && (int32_t)(nowMs - s_restartAt) >= 0; }

bool updating() { return ota::active(); }
const FwStatus& fwStatus() { return s_fw; }

const Status& status() { return s_status; }

}  // namespace bletx
