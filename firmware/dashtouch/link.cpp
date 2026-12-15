#include "link.h"
#include "typing_gate.h"
#include "config.h"
#include "secrets.h"
#include "vectors.h"
#include "r503.h"
#include "led.h"
#include "settings.h"
#include "esp_random.h"
#include "mbedtls/md.h"
#include "mbedtls/gcm.h"

extern bool g_sensorOk;
extern uint16_t g_capacity;
extern R503 Sensor;

void (*linkOnEnroll)(uint16_t) = nullptr;
void (*linkOnDelete)(uint16_t) = nullptr;
void (*linkOnFpSwapChanged)() = nullptr;

static uint32_t s_counter = 0;
static uint8_t s_lastNonce[16];
static bool s_evPending = false;

// Transient session state only — deliberately not persisted to NVS. A
// device stuck paused across a reboot would be a bad failure, and the
// helper re-sends PAUSE 0 on every connect anyway.
static bool s_paused = false;
static uint32_t s_pauseDeadline = 0;
// If no PAUSE 1 refresh arrives within this window, auto-resume. A closed
// browser tab or crashed helper must never leave the sensor permanently
// deaf. See docs/protocol.md.
static const uint32_t kPauseTimeoutMs = 90000;

static bool hmac256(const uint8_t* key, size_t klen,
                    const uint8_t* msg, size_t mlen, uint8_t out[32]) {
  const mbedtls_md_info_t* info = mbedtls_md_info_from_type(MBEDTLS_MD_SHA256);
  return info && mbedtls_md_hmac(info, key, klen, msg, mlen, out) == 0;
}

void linkFinish() {
  s_evPending = false;
  typing::wipe(s_lastNonce);
}

bool linkApproved(const char* line, const uint8_t* challenge) {
  return typing::verify(line, s_lastNonce, challenge,
    [](const uint8_t* msg, size_t len, uint8_t* out) {
      return hmac256(PAIRING_KEY, 32, msg, len, out);
    });
}

static int fromHex(const char* in, uint8_t* out, size_t maxN) {
  size_t len = strlen(in);
  if (len % 2 || len / 2 > maxN) return -1;
  for (size_t i = 0; i < len / 2; i++) {
    auto digit = [](char c) -> int {
      if (c >= '0' && c <= '9') return c - '0';
      if (c >= 'a' && c <= 'f') return c - 'a' + 10;
      if (c >= 'A' && c <= 'F') return c - 'A' + 10;
      return -1;
    };
    int hi = digit(in[2*i]), lo = digit(in[2*i+1]);
    if (hi < 0 || lo < 0) return -1;
    out[i] = uint8_t(hi * 16 + lo);
  }
  return (int)(len / 2);
}

bool linkBuildEv(uint16_t slot, uint16_t score, char* out, size_t outLen) {
  linkFinish();
  esp_fill_random(s_lastNonce, sizeof(s_lastNonce));
  const uint8_t zero[16]{};
  if (!memcmp(s_lastNonce, zero, 16)) return false;
  s_counter++;
  s_evPending = true;

  char nonceHex[33];
  typing::hex(s_lastNonce, 16, nonceHex);
  char canonical[96];
  snprintf(canonical, sizeof(canonical), "EV %s %lu %u %u",
           nonceHex, (unsigned long)s_counter, slot, score);
  typing::Bytes<32> mac;
  bool ok = hmac256(PAIRING_KEY, 32, (const uint8_t*)canonical, strlen(canonical), mac.data);
  if (ok) {
    char macHex[65];
    typing::hex(mac.data, 32, macHex);
    int n = snprintf(out, outLen, "%s %s", canonical, macHex);
    ok = n > 0 && size_t(n) < outLen;
    typing::wipe(macHex);
  }
  typing::wipe(nonceHex);
  typing::wipe(canonical);
  if (!ok) linkFinish();
  return ok;
}

static bool deriveResponseKey(const uint8_t nonce[16], uint8_t out[32]) {
  uint8_t msg[21];
  memcpy(msg, "DTPW1", 5);
  memcpy(msg + 5, nonce, 16);
  bool ok = hmac256(PAIRING_KEY, 32, msg, sizeof(msg), out);
  typing::wipe(msg);
  return ok;
}

size_t linkDecryptPw(const char* line, char* pwOut, size_t pwLen) {
  if (!s_evPending) return false;
  s_evPending = false;
  // Parse: PW <gcmnonce_hex24> <ct_hex>
  if (strncmp(line, "PW ", 3) != 0) return false;
  const char* p = line + 3;
  const char* sp = strchr(p, ' ');
  if (!sp || (size_t)(sp - p) != 24) return false;

  char gcmHex[25];
  memcpy(gcmHex, p, 24);
  gcmHex[24] = 0;
  typing::Bytes<12> gcmNonce;
  int decoded = fromHex(gcmHex, gcmNonce.data, 12);
  typing::wipe(gcmHex);
  if (decoded != 12) return 0;

  typing::Bytes<192> ctbuf;
  int ctLen = fromHex(sp + 1, ctbuf.data, sizeof(ctbuf.data));
  if (ctLen < 17) return false;  // at least 1 byte + 16-byte tag
  size_t ptLen = ctLen - 16;
  if (ptLen >= pwLen) return false;

  typing::Bytes<32> key;
  if (!deriveResponseKey(s_lastNonce, key.data)) return 0;

  mbedtls_gcm_context g;
  mbedtls_gcm_init(&g);
  int rc = mbedtls_gcm_setkey(&g, MBEDTLS_CIPHER_ID_AES, key.data, 256);
  if (!rc) rc = mbedtls_gcm_auth_decrypt(&g, ptLen, gcmNonce.data, 12,
                                          nullptr, 0, ctbuf.data + ptLen, 16,
                                          ctbuf.data, (uint8_t*)pwOut);
  mbedtls_gcm_free(&g);

  if (rc != 0) {
    memset(pwOut, 0, pwLen);  // Unauthenticated plaintext must never survive
    return false;
  }
  pwOut[ptLen] = 0;
  return ptLen;
}

void linkHandleCommand(const String& line) {
  if (line == "PING") {
    Serial.println("PONG");
  } else if (line == "STATUS") {
    Serial.printf("STATUS_OK proto=1 fw=%s sensor=%s cap=%u paused=%u gate=1\n",
                  DT_FW_VERSION, g_sensorOk ? "ok" : "fail", g_capacity,
                  linkIsPaused() ? 1 : 0);
  } else if (line.startsWith("PAUSE ")) {
    String valStr = line.substring(6);
    valStr.trim();
    if (valStr == "0" || valStr == "1") {
      s_paused = (valStr == "1");
      s_pauseDeadline = millis() + kPauseTimeoutMs;  // harmless when resuming
      Serial.printf("PAUSE_OK %u\n", s_paused ? 1 : 0);
    } else {
      Serial.println("PAUSE_FAIL");
    }
  } else if (line == "SELFTEST") {
    Serial.println(linkSelfTest() ? "SELFTEST_OK" : "SELFTEST_FAIL");
  } else if (line == "INDEX") {
    uint8_t bitmap[32];
    int c = Sensor.readIndexTable(0, bitmap);
    if (c == 0) {
      char hex[65];
      typing::hex(bitmap, 32, hex);
      Serial.printf("INDEX_OK %s\n", hex);
    } else {
      Serial.printf("INDEX_FAIL %d\n", c);
    }
  } else if (line.startsWith("ENROLL ")) {
    uint16_t slot = line.substring(7).toInt();
    if (slot >= DT_MIN_SLOT && slot <= DT_MAX_SLOT && linkOnEnroll)
      linkOnEnroll(slot);
    else
      Serial.println("ENROLL_FAIL badslot");
  } else if (line.startsWith("DELETE ")) {
    uint16_t slot = line.substring(7).toInt();
    if (slot >= DT_MIN_SLOT && slot <= DT_MAX_SLOT && linkOnDelete)
      linkOnDelete(slot);
    else
      Serial.println("DELETE_FAIL badslot");
  } else if (line == "SETTINGS") {
    Serial.printf("SETTINGS_OK idle_color=%u idle_style=%u press_enter=%u fp_swap=%u\n",
                  settingsIdleColor(), settingsIdleStyle(),
                  settingsPressEnter() ? 1 : 0, settingsFpSwap() ? 1 : 0);
  } else if (line.startsWith("SET ")) {
    // "SET <key> <value>"
    String rest = line.substring(4);
    int sp = rest.indexOf(' ');
    String key = sp >= 0 ? rest.substring(0, sp) : rest;
    String valStr = sp >= 0 ? rest.substring(sp + 1) : "";
    long val = valStr.toInt();
    if (key == "idle_color") {
      if (val >= 0 && val <= 7 && settingsSetIdleColor((uint8_t)val)) {
        Serial.printf("SET_OK idle_color %u\n", (unsigned)val);
        ledApplyIdleNow();
      } else {
        Serial.println("SET_FAIL idle_color");
      }
    } else if (key == "idle_style") {
      if (val >= 1 && val <= 2 && settingsSetIdleStyle((uint8_t)val)) {
        Serial.printf("SET_OK idle_style %u\n", (unsigned)val);
        ledApplyIdleNow();
      } else {
        Serial.println("SET_FAIL idle_style");
      }
    } else if (key == "press_enter") {
      bool v = (val != 0);
      settingsSetPressEnter(v);
      Serial.printf("SET_OK press_enter %u\n", v ? 1 : 0);
    } else if (key == "fp_swap") {
      bool v = (val != 0);
      settingsSetFpSwap(v);
      // A live re-init was tried (twice) and shown on real hardware to be
      // unreliable — see doFpSwapChanged()'s comment in the .ino. It marks
      // the sensor state unverified rather than guessing; reboot_required
      // tells the caller a power-cycle is the only way to actually find
      // out whether the new orientation works.
      if (linkOnFpSwapChanged) linkOnFpSwapChanged();
      Serial.printf("SET_OK fp_swap %u reboot_required\n", v ? 1 : 0);
    } else {
      Serial.printf("SET_FAIL %s\n", key.c_str());
    }
  } else if (line.length()) {
    Serial.printf("UNKNOWN_CMD %s\n", line.c_str());
  }
  Serial.flush();
}

bool linkIsPaused() {
  return s_paused;
}

void linkTickPause() {
  if (s_paused && millis() >= s_pauseDeadline) {
    s_paused = false;  // auto-resume: no refresh arrived in time
    // Unsolicited — the firmware decided this on its own, not in reply to
    // a host command, so the host has to be told rather than asked. Same
    // line shape as a host-initiated PAUSE 0's reply, so the helper's
    // existing PAUSE_OK parsing picks it up with no special-casing.
    Serial.println("PAUSE_OK 0");
    Serial.flush();
  }
}

bool linkSelfTest() {
  // 1) HMAC over the vector canonical string must match TV_HMAC.
  char nonceHex[33];
  typing::hex(TV_NONCE, 16, nonceHex);
  char canonical[96];
  snprintf(canonical, sizeof(canonical), "EV %s %lu %u %u",
           nonceHex, (unsigned long)TV_COUNTER, TV_SLOT, TV_SCORE);
  uint8_t mac[32];
  hmac256(TV_KEY, 32, (const uint8_t*)canonical, strlen(canonical), mac);
  if (memcmp(mac, TV_HMAC, 32) != 0) return false;

  // 2) Decrypting TV_PW_LINE with the vector key/nonce must yield
  //    TV_PASSWORD. Temporarily wire the static state to vector values.
  uint8_t savedNonce[16];
  memcpy(savedNonce, s_lastNonce, 16);
  bool savedPending = s_evPending;

  memcpy(s_lastNonce, TV_NONCE, 16);
  s_evPending = true;
  // deriveResponseKey uses PAIRING_KEY, but vectors use TV_KEY — check
  // the derived key directly instead of going through linkDecryptPw:
  uint8_t msg[21];
  memcpy(msg, "DTPW1", 5);
  memcpy(msg + 5, TV_NONCE, 16);
  uint8_t rkey[32];
  hmac256(TV_KEY, 32, msg, sizeof(msg), rkey);
  bool keyOk = (memcmp(rkey, TV_RESPONSE_KEY, 32) == 0);

  // 3) GCM-decrypt the vector PW line with the vector response key.
  const char* sp1 = TV_PW_LINE + 3;
  const char* sp2 = strchr(sp1, ' ');
  char gcmHex[25];
  memcpy(gcmHex, sp1, 24);
  gcmHex[24] = 0;
  uint8_t gcmNonce[12];
  fromHex(gcmHex, gcmNonce, sizeof(gcmNonce));
  uint8_t ctbuf[64];
  int ctLen = fromHex(sp2 + 1, ctbuf, sizeof(ctbuf));
  uint8_t pt[48] = {0};
  mbedtls_gcm_context g;
  mbedtls_gcm_init(&g);
  mbedtls_gcm_setkey(&g, MBEDTLS_CIPHER_ID_AES, TV_RESPONSE_KEY, 256);
  int rc = mbedtls_gcm_auth_decrypt(&g, ctLen - 16, gcmNonce, 12, nullptr, 0,
                                    ctbuf + ctLen - 16, 16, ctbuf, pt);
  mbedtls_gcm_free(&g);
  bool ptOk = (rc == 0 && strcmp((char*)pt, TV_PASSWORD) == 0);

  memcpy(s_lastNonce, savedNonce, 16);
  s_evPending = savedPending;
  return keyOk && ptOk;
}
