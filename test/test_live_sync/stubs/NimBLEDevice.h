#pragma once
// The radio, as src/ble_transfer.cpp uses it. The test plays the phone.
#include <stdint.h>
#include <string>
#include <vector>

#define BLE_HS_CONN_HANDLE_NONE 0xFFFF
#define BLE_HS_ADV_F_DISC_GEN 2
#define BLE_HS_ADV_F_BREDR_UNSUP 4
namespace NIMBLE_PROPERTY {
enum { WRITE = 1, WRITE_NR = 2, NOTIFY = 4 };
}
struct NimBLEUUID {
  NimBLEUUID(const char*) {}
};
struct NimBLEConnInfo {
  uint16_t getConnHandle() const { return 1; }
  uint16_t getMTU() const { return 247; }
};
struct NimBLEAttValue : std::vector<uint8_t> {};
struct NimBLECharacteristic;
struct NimBLECharacteristicCallbacks {
  virtual ~NimBLECharacteristicCallbacks() {}
  virtual void onWrite(NimBLECharacteristic*, NimBLEConnInfo&) {}
};
struct NimBLECharacteristic {
  NimBLEAttValue value;
  NimBLECharacteristicCallbacks* cb = nullptr;
  const NimBLEAttValue& getValue() const { return value; }
  void setCallbacks(NimBLECharacteristicCallbacks* c) { cb = c; }
  bool notify(const uint8_t* d, size_t n, uint16_t);  // the test's
};
struct NimBLEServer;
struct NimBLEServerCallbacks {
  virtual ~NimBLEServerCallbacks() {}
  virtual void onConnect(NimBLEServer*, NimBLEConnInfo&) {}
  virtual void onDisconnect(NimBLEServer*, NimBLEConnInfo&, int) {}
  virtual void onMTUChange(uint16_t, NimBLEConnInfo&) {}
};
struct NimBLEService {
  NimBLECharacteristic rx, tx;
  NimBLECharacteristic* createCharacteristic(const char*, int props, int) {
    return props & NIMBLE_PROPERTY::NOTIFY ? &tx : &rx;
  }
};
struct NimBLEServer {
  NimBLEServerCallbacks* cb = nullptr;
  NimBLEService service;
  void setCallbacks(NimBLEServerCallbacks* c) { cb = c; }
  void advertiseOnDisconnect(bool) {}
  NimBLEService* createService(const char*) { return &service; }
  void disconnect(uint16_t);  // the test's
};
struct NimBLEAdvertisementData {
  void setFlags(int) {}
  void setCompleteServices(NimBLEUUID) {}
  void setName(const char*) {}
};
struct NimBLEAdvertising {
  bool on = false, stuck = false;
  void setAdvertisementData(NimBLEAdvertisementData&) {}
  void setScanResponseData(NimBLEAdvertisementData&) {}
  void enableScanResponse(bool) {}
  void setMinInterval(uint16_t) {}
  void setMaxInterval(uint16_t) {}
  bool isAdvertising() { return on; }
  bool start() { return on = !stuck; }
};
struct NimBLEDevice {
  static NimBLEServer* server() {
    static NimBLEServer s;
    return &s;
  }
  static void init(const char*) {}
  static void setMTU(uint16_t) {}
  static NimBLEServer* createServer() { return server(); }
  static NimBLEAdvertising* getAdvertising() {
    static NimBLEAdvertising a;
    return &a;
  }
  static bool startAdvertising() { return getAdvertising()->start(); }
  static void stopAdvertising() { getAdvertising()->on = false; }
};
