#include "ota.h"

#include <Arduino.h>
#include <Preferences.h>
#include <esp_ota_ops.h>
#include <mbedtls/pk.h>
#include <mbedtls/sha256.h>

#include "battery.h"
#include "ble_transfer.h"
#include "config.h"
#include "fw_version.h"
#include "gps.h"
#include "ota_key.h"
#include "storage.h"
#include "track_logger.h"

// Arduino marks a new image good as soon as it starts unless this says we'll
// do it ourselves, after the self-test. (Only matters if the bootloader was
// built with rollback on; the trial counter below works either way.)
extern "C" bool verifyRollbackLater() { return true; }

namespace ota {

static const char* kNs = "ota";  // NVS: trial (u8), tries (u8), prev (slot label), result (u8)

// ---- Trial and rollback ----

static bool s_trial = false;  // running new firmware that hasn't passed its self-test
static bool s_decided = false;
static Result s_result = RESULT_NONE;

static void rollBack(const char* why) {
  Serial.printf("[ota] rolling back: %s\n", why);
  Preferences p;
  p.begin(kNs, false);
  String prev = p.getString("prev", "");
  p.putUChar("trial", 0);
  p.putUChar("tries", 0);
  p.putUChar("result", RESULT_ROLLED_BACK);
  p.putString("note", why);  // logged by logBoot() once the card is up
  p.end();
  const esp_partition_t* old =
      prev.length() ? esp_partition_find_first(ESP_PARTITION_TYPE_APP, ESP_PARTITION_SUBTYPE_ANY, prev.c_str())
                    : nullptr;
  if (!old) old = esp_ota_get_next_update_partition(nullptr);  // the other slot
  esp_err_t e = old ? esp_ota_set_boot_partition(old) : ESP_FAIL;
  if (e != ESP_OK) {
    // Nothing to go back to. Keep running this one rather than loop.
    Serial.printf("[ota] can't roll back (%s), keeping this firmware\n", esp_err_to_name(e));
    esp_ota_mark_app_valid_cancel_rollback();
    s_trial = false;
    s_decided = true;
    s_result = RESULT_ROLLED_BACK;
    return;
  }
  delay(200);
  esp_restart();
}

// Both catch buttons held while turning on, for OTA_SLOT_SWITCH_HOLD_MS:
// boot the other slot. For firmware that passes its self-test but misbehaves.
static void checkManualSwitch() {
  static const uint8_t pins[] = ANGLER_BUTTON_PINS;
  if (sizeof(pins) < 2) return;
  auto bothDown = [] {
    for (uint8_t p : pins) {
      pinMode(p, INPUT_PULLUP);
    }
    delay(2);
    for (uint8_t p : pins) {
      if (digitalRead(p) != LOW) return false;
    }
    return true;
  };
  if (!bothDown()) return;
  uint32_t start = millis();
  while (millis() - start < OTA_SLOT_SWITCH_HOLD_MS) {
    if (!bothDown()) return;
    delay(20);
  }
  const esp_partition_t* other = esp_ota_get_next_update_partition(nullptr);
  esp_app_desc_t desc;
  if (!other || esp_ota_get_partition_description(other, &desc) != ESP_OK) {
    Serial.println("[ota] both buttons held, but the other slot is empty");
    return;
  }
  if (esp_ota_set_boot_partition(other) != ESP_OK) {
    Serial.println("[ota] both buttons held, but the other slot's firmware isn't valid");
    return;
  }
  Serial.printf("[ota] both buttons held: switching to slot %s\n", other->label);
  Preferences p;
  p.begin(kNs, false);
  p.putUChar("trial", 0);
  p.putUChar("tries", 0);
  p.end();
  // Wait for the buttons to be let go, so the next start doesn't switch back.
  while (bothDown() && millis() - start < 15000) delay(20);
  esp_restart();
}

void bootCheck() {
  checkManualSwitch();
  Preferences p;
  p.begin(kNs, false);
  s_result = (Result)p.getUChar("result", RESULT_NONE);
  if (p.getUChar("trial", 0)) {
    uint8_t tries = p.getUChar("tries", 0) + 1;
    p.putUChar("tries", tries);
    p.end();
    Serial.printf("[ota] new firmware on trial, start %u of %u\n", tries, OTA_MAX_TRIAL_BOOTS);
    s_trial = true;
    if (tries > OTA_MAX_TRIAL_BOOTS) return rollBack("no self-test pass in 3 starts");
    s_result = RESULT_ON_TRIAL;
    return;
  }
  p.end();
  // Not on trial: make sure a bootloader with rollback on doesn't revert us.
  esp_ota_mark_app_valid_cancel_rollback();
  s_decided = true;
}

void logBoot() {
  Preferences p;
  p.begin(kNs, false);
  String note = p.getString("note", "");
  if (note.length()) {
    tracklog::logEvent("fw_rollback", note.c_str(), millis());
    p.remove("note");
  }
  p.end();
}

void selfTest(uint32_t nowMs) {
  if (s_decided || !s_trial) return;
  if (nowMs < OTA_SELFTEST_MS) return;
  s_decided = true;
  if (!storage::mounted()) return rollBack("self-test: no SD card");
  if (!gpsrx::commsOk(nowMs)) return rollBack("self-test: no GPS data");
  // Without Bluetooth no later update could get in either.
  if (!bletx::status().advertising && !bletx::status().connected) return rollBack("self-test: no Bluetooth");
  esp_ota_mark_app_valid_cancel_rollback();
  Preferences p;
  p.begin(kNs, false);
  p.putUChar("trial", 0);
  p.putUChar("tries", 0);
  p.putUChar("result", RESULT_UPDATED);
  p.end();
  s_trial = false;
  s_result = RESULT_UPDATED;
  Serial.println("[ota] self-test passed, keeping this firmware");
  tracklog::logEvent("fw_ok", FW_VERSION, nowMs);
}

// ---- The receiver ----

static const esp_partition_t* s_target = nullptr;
static esp_ota_handle_t s_handle = 0;
static bool s_active = false;
static uint32_t s_size = 0, s_received = 0, s_build = 0;
static mbedtls_sha256_context s_sha;

void abort() {
  if (!s_active) return;
  esp_ota_abort(s_handle);
  mbedtls_sha256_free(&s_sha);
  s_active = false;
  Serial.printf("[ota] aborted at %lu of %lu bytes\n", (unsigned long)s_received, (unsigned long)s_size);
}

bool keyReady() { return sizeof(OTA_PUBLIC_KEY_PEM) > 1; }

Error begin(uint32_t size, uint32_t build, bool allowOlder) {
  abort();
  if (!keyReady()) return ERR_NO_KEY;
  if (battery::source() == battery::Source::Battery && battery::millivolts() < OTA_MIN_BATT_MV) return ERR_BATTERY;
  if (build <= runningBuild() && !allowOlder) return ERR_NOT_NEWER;
  s_target = esp_ota_get_next_update_partition(nullptr);
  if (!s_target) return ERR_FLASH;
  if (size == 0 || size > s_target->size) return ERR_TOO_BIG;
  // Sequential writes erase each sector as it's reached, so nothing blocks for
  // the seconds a whole-slot erase takes.
  esp_err_t e = esp_ota_begin(s_target, OTA_WITH_SEQUENTIAL_WRITES, &s_handle);
  if (e != ESP_OK) {
    Serial.printf("[ota] begin failed: %s\n", esp_err_to_name(e));
    return ERR_FLASH;
  }
  mbedtls_sha256_init(&s_sha);
  mbedtls_sha256_starts(&s_sha, 0);
  s_active = true;
  s_size = size;
  s_build = build;
  s_received = 0;
  Serial.printf("[ota] receiving %lu bytes, build %lu, into %s\n", (unsigned long)size, (unsigned long)build,
                s_target->label);
  return OK;
}

Error write(uint32_t offset, const uint8_t* data, size_t len) {
  if (!s_active) return ERR_NOT_STARTED;
  if (offset != s_received || s_received + len > s_size) return ERR_OFFSET;
  esp_err_t e = esp_ota_write(s_handle, data, len);
  if (e != ESP_OK) {
    Serial.printf("[ota] write failed at %lu: %s\n", (unsigned long)offset, esp_err_to_name(e));
    return ERR_FLASH;
  }
  mbedtls_sha256_update(&s_sha, data, len);
  s_received += len;
  return OK;
}

// The build signs SHA-256(image) followed by the build number (u32 LE), so a
// signed image can't be passed off under a newer build number.
static bool signatureOk(const uint8_t hash[32], const uint8_t* sig, size_t sigLen) {
  uint8_t manifest[36];
  memcpy(manifest, hash, 32);
  manifest[32] = s_build;
  manifest[33] = s_build >> 8;
  manifest[34] = s_build >> 16;
  manifest[35] = s_build >> 24;
  uint8_t digest[32];
  mbedtls_sha256(manifest, sizeof(manifest), digest, 0);

  mbedtls_pk_context pk;
  mbedtls_pk_init(&pk);
  int r = mbedtls_pk_parse_public_key(&pk, (const unsigned char*)OTA_PUBLIC_KEY_PEM, sizeof(OTA_PUBLIC_KEY_PEM));
  if (r == 0) r = mbedtls_pk_verify(&pk, MBEDTLS_MD_SHA256, digest, sizeof(digest), sig, sigLen);
  mbedtls_pk_free(&pk);
  if (r != 0) Serial.printf("[ota] signature check failed: -0x%04x\n", (unsigned)-r);
  return r == 0;
}

Error finish(const uint8_t* sig, size_t sigLen) {
  if (!s_active) return ERR_NOT_STARTED;
  if (s_received != s_size) return ERR_SHORT;
  uint8_t hash[32];
  mbedtls_sha256_finish(&s_sha, hash);
  if (!signatureOk(hash, sig, sigLen)) {
    abort();
    return ERR_SIGNATURE;
  }
  mbedtls_sha256_free(&s_sha);
  s_active = false;
  esp_err_t e = esp_ota_end(s_handle);  // checks the image's own header and checksum
  if (e != ESP_OK) {
    Serial.printf("[ota] image check failed: %s\n", esp_err_to_name(e));
    return ERR_IMAGE;
  }
  e = esp_ota_set_boot_partition(s_target);
  if (e != ESP_OK) {
    Serial.printf("[ota] can't set boot slot: %s\n", esp_err_to_name(e));
    return ERR_IMAGE;
  }
  const esp_partition_t* running = esp_ota_get_running_partition();
  Preferences p;
  p.begin(kNs, false);
  p.putString("prev", running ? running->label : "");
  p.putUChar("trial", 1);
  p.putUChar("tries", 0);
  p.putUChar("result", RESULT_NONE);
  p.end();
  char detail[40];
  snprintf(detail, sizeof(detail), "build %lu from %s", (unsigned long)s_build, FW_VERSION);
  tracklog::logEvent("fw_update", detail, millis());
  Serial.printf("[ota] update ready in %s, restarting into it\n", s_target->label);
  return OK;
}

bool active() { return s_active; }
uint32_t received() { return s_received; }
uint32_t size() { return s_size; }
uint32_t incomingBuild() { return s_build; }

uint32_t runningBuild() { return FW_BUILD; }

uint32_t maxSize() {
  const esp_partition_t* other = esp_ota_get_next_update_partition(nullptr);
  return other ? other->size : 0;
}

uint8_t runningSlot() {
  const esp_partition_t* running = esp_ota_get_running_partition();
  return running && running->subtype == ESP_PARTITION_SUBTYPE_APP_OTA_1 ? 1 : 0;
}

Result lastResult() { return s_result; }

const char* errorText(Error e) {
  switch (e) {
    case OK: return "OK";
    case ERR_BATTERY: return "Battery too low to update";
    case ERR_TOO_BIG: return "Firmware too big";
    case ERR_NOT_NEWER: return "Not newer than this firmware";
    case ERR_OFFSET: return "Data out of order";
    case ERR_FLASH: return "Flash write failed";
    case ERR_SIGNATURE: return "Signature check failed";
    case ERR_IMAGE: return "Not a valid firmware image";
    case ERR_NO_KEY: return "Updates not set up (no key)";
    case ERR_NOT_STARTED: return "No update in progress";
    case ERR_SHORT: return "Update incomplete";
  }
  return "Update failed";
}

}  // namespace ota
