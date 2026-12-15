// Dashboard Touch firmware — see docs/protocol.md for every line this
// prints or accepts.
#include <Arduino.h>
#include <USB.h>
#include <USBHIDKeyboard.h>
#include "config.h"
#include "r503.h"
#include "led.h"
#include "link.h"
#include "settings.h"
#include "typing_gate.h"
#include "esp_random.h"

HardwareSerial FingerSerial(1);
R503 Sensor;
USBHIDKeyboard Keyboard;

bool g_sensorOk = false;
uint16_t g_capacity = 0;

static char s_cmdBuf[128];
static size_t s_cmdUsed = 0;
static bool s_discardLine = false;
static uint32_t s_lastPoll = 0;

// ---------------------------------------------------------------- enroll
static void doEnroll(uint16_t slot) {
  ledSet(DT_LED_ENROLL_PLACE);
  Serial.println("ENROLL_WAIT_FINGER_1");
  Serial.flush();

  uint32_t deadline = millis() + 15000;
  while (millis() < deadline && Sensor.genImg() != 0) delay(50);
  if (Sensor.img2Tz(1) != 0) {
    Serial.println("ENROLL_FAIL capture1");
    ledSet(DT_LED_ENROLL_FAIL);
    delay(DT_RESULT_HOLD_MS);
    ledSet(DT_LED_IDLE);
    return;
  }

  ledSet(DT_LED_ENROLL_LIFT);
  Serial.println("ENROLL_REMOVE_FINGER");
  Serial.flush();
  deadline = millis() + 8000;
  while (millis() < deadline && Sensor.genImg() == 0) delay(100);
  delay(300);

  ledSet(DT_LED_ENROLL_PLACE);
  Serial.println("ENROLL_WAIT_FINGER_2");
  Serial.flush();
  deadline = millis() + 15000;
  while (millis() < deadline && Sensor.genImg() != 0) delay(50);
  if (Sensor.img2Tz(2) != 0) {
    Serial.println("ENROLL_FAIL capture2");
    ledSet(DT_LED_ENROLL_FAIL);
    delay(DT_RESULT_HOLD_MS);
    ledSet(DT_LED_IDLE);
    return;
  }

  if (Sensor.regModel() != 0) {
    Serial.println("ENROLL_FAIL regmodel");
    ledSet(DT_LED_ENROLL_FAIL);
    delay(DT_RESULT_HOLD_MS);
    ledSet(DT_LED_IDLE);
    return;
  }
  if (Sensor.storeTemplate(slot) != 0) {
    Serial.println("ENROLL_FAIL store");
    ledSet(DT_LED_ENROLL_FAIL);
    delay(DT_RESULT_HOLD_MS);
    ledSet(DT_LED_IDLE);
    return;
  }

  Serial.printf("ENROLL_OK %u\n", slot);
  Serial.flush();
  ledSet(DT_LED_ENROLL_OK);
  delay(DT_RESULT_HOLD_MS);
  ledSet(DT_LED_IDLE);
}

// Selects the sensor UART pins per the stored fp_swap setting and
// (re)starts FingerSerial on them. Shared by setup() and the fp_swap
// SET handler so there's exactly one place pin orientation is decided.
static void initSensorUart() {
  bool fpSwap = settingsFpSwap();
  int rxPin = fpSwap ? DT_FP_TX_PIN : DT_FP_RX_PIN;
  int txPin = fpSwap ? DT_FP_RX_PIN : DT_FP_TX_PIN;
  FingerSerial.end();
  Sensor.begin(FingerSerial, rxPin, txPin, DT_UART_BAUD);
}

// Called after `SET fp_swap <n>` persists the new value.
//
// Two live re-init strategies were built and flash-tested on real
// hardware here: a plain FingerSerial.end()/begin() cycle, and a second
// attempt adding gpio_reset_pin() on both sensor pins to fully detach
// them from the GPIO matrix before reassigning. Neither reliably
// restored a working sensor link in the swapped orientation. Worse, the
// second attempt produced a false "handshake succeeded" reading
// immediately after the remap — passing a stale or spurious read as a
// genuine verification, which is worse than doing nothing, because it
// tells the person their wiring is fine when it might not be.
//
// Only a real reboot — which re-runs setup()'s initSensorUart() +
// verifyPassword() from a clean chip state — has ever been shown to
// bring the sensor back correctly after a pin-orientation change. So
// this function no longer touches the live UART/GPIO state at all: it
// leaves whatever link setup() established alone, and marks the sensor
// state unverified so nothing downstream (STATUS, the web UI, the CLI)
// can report a health reading we haven't actually confirmed. The
// SET_OK reply carries reboot_required so callers know to ask for a
// power-cycle instead of trusting an on-the-spot check.
static void doFpSwapChanged() {
  g_sensorOk = false;
  ledSet(DT_LED_BOOT_FAIL);
  boardLedRed(true);
}

static void doDelete(uint16_t slot) {
  if (Sensor.deleteTemplate(slot) == 0)
    Serial.printf("DELETE_OK %u\n", slot);
  else
    Serial.printf("DELETE_FAIL %u\n", slot);
  Serial.flush();
}

// ----------------------------------------------------------------- match
struct MatchIO {
  uint32_t now() { return millis(); }
  int read() { return Serial.available() ? Serial.read() : -1; }
  void idle() { delay(1); }
  void pause(bool on) { linkPause(on); }
  bool blocked() { return linkIsPaused() || Serial.available() > 0; }
  void discard() { s_discardLine = true; }
  size_t decrypt(const char* line, char* out, size_t n) { return linkDecryptPw(line, out, n); }
  bool random(uint8_t* challenge) {
    esp_fill_random(challenge, 16); // void API; gate rejects zero and repeated results
    return true;
  }
  void request(const uint8_t* challenge) {
    char encoded[33];
    typing::hex(challenge, 16, encoded);
    Serial.printf("CHECK %s\n", encoded);
    typing::wipe(encoded);
    Serial.flush();
  }
  bool approved(const char* line, const uint8_t* challenge) { return linkApproved(line, challenge); }
  bool write(uint8_t c) { return Keyboard.write(c) == 1; }
  void finish() { linkFinish(); }
};

static void handleMatch(uint16_t slot, uint16_t score) {
  char ev[192];
  if (!linkBuildEv(slot, score, ev, sizeof(ev))) {
    typing::wipe(ev);
    Serial.println("ERR typing_stopped");
    return;
  }
  Serial.println("TOUCH");
  Serial.println(ev);
  typing::wipe(ev);
  Serial.flush();

  MatchIO io;
  typing::Result result = typing::run(io, settingsPressEnter());
  if (result == typing::Result::Complete) {
    Serial.println("TYPED");
    ledSet(DT_LED_MATCH);
    delay(DT_RESULT_HOLD_MS);
    ledSet(DT_LED_IDLE);
  } else {
    Serial.println(result == typing::Result::Timeout ? "ERR helper_timeout" :
                   result == typing::Result::BadResponse ? "ERR bad_response" : "ERR typing_stopped");
    ledSet(DT_LED_HELPER_WAIT);
  }
  Serial.flush();
}

// ---------------------------------------------------------------- serial
void pollSerialCommands() {
  while (Serial.available()) {
    int c = Serial.read();
    if (c < 0) break;
    if (c == '\n') {
      s_cmdBuf[s_cmdUsed] = 0;
      bool stale = s_discardLine || !strncmp(s_cmdBuf, "PW ", 3) ||
                   !strncmp(s_cmdBuf, "CONTINUE ", 9) || !strcmp(s_cmdBuf, "STOP");
      String line(stale ? "" : s_cmdBuf);
      typing::wipe(s_cmdBuf);
      s_cmdUsed = 0;
      s_discardLine = false;
      if (stale) continue;
      line.trim();
      // Any successful host exchange clears a stale yellow.
      if (line.length()) ledSet(DT_LED_IDLE);
      linkHandleCommand(line);
    } else if (c != '\r' && !s_discardLine) {
      if (s_cmdUsed == sizeof(s_cmdBuf)-1 || c < 32 || c > 126) s_discardLine = true;
      else s_cmdBuf[s_cmdUsed++] = char(c);
    }
  }
}

// ------------------------------------------------------------ setup/loop
void setup() {
  Serial.begin(115200);
  Keyboard.begin();
  USB.begin();
  delay(1500);

#if DT_USE_WAKEUP_PIN
  pinMode(DT_WAKEUP_PIN, INPUT);
#endif

  settingsInit();  // load idle_color/idle_style/press_enter/fp_swap before the first ledSet

  initSensorUart();  // honors the stored fp_swap orientation
  ledInit(&Sensor);
  linkOnEnroll = doEnroll;
  linkOnDelete = doDelete;
  linkOnFpSwapChanged = doFpSwapChanged;

  Serial.printf("BOOT dashtouch %s proto=1\n", DT_FW_VERSION);

  g_sensorOk = (Sensor.verifyPassword() == 0);
  if (g_sensorOk) {
    Sensor.readSysPara(&g_capacity, nullptr);
    Serial.println("READY");
    ledSet(DT_LED_IDLE);
    boardLedRed(false);
  } else {
    Serial.println("ERR sensor_unreachable");
    ledSet(DT_LED_BOOT_FAIL);
    boardLedRed(true);
  }
  Serial.flush();
}

void loop() {
  pollSerialCommands();

  // Unconditional, every iteration, before any gate below: this is what
  // guarantees a pause can never outlive its 90s deadline. A version of
  // this that only ran inside the g_sensorOk/poll-throttle gate (or worse,
  // only as a side effect of asking "are we paused?") could get starved by
  // exactly those gates — see docs/protocol.md's Pause section.
  linkTickPause();

  if (!g_sensorOk || millis() - s_lastPoll < DT_POLL_MS) {
    delay(5);
    return;
  }
  s_lastPoll = millis();

  // Paused (e.g. a naming/renaming field is focused in the web UI): skip
  // the whole match scan — no GenImg poll, no ring change, no EV — so the
  // device can't type a password into a text field. The 90s auto-resume
  // (linkTickPause(), above) is a dead helper's/closed tab's backstop, not
  // the normal path off this state.
  if (linkIsPaused() || s_cmdUsed || s_discardLine) {
    delay(5);
    return;
  }

#if DT_USE_WAKEUP_PIN
  // Optional: skip the UART round-trip entirely until WAKEUP asserts.
  if (digitalRead(DT_WAKEUP_PIN) != DT_WAKEUP_ACTIVE) return;
#endif

  // Silent poll: no LED change unless a finger is actually present.
  if (Sensor.genImg() != 0) return;

  ledSet(DT_LED_READING);
  if (Sensor.img2Tz(1) != 0) {
    ledSet(DT_LED_IDLE);
    return;
  }

  uint16_t slot = 0, score = 0;
  if (Sensor.search(&slot, &score) == 0 && score > 0) {
    handleMatch(slot, score);
    pollSerialCommands(); // acknowledge a queued pause before the finger-lift wait
  } else {
    Serial.println("NO_MATCH");
    Serial.flush();
    ledSet(DT_LED_NOMATCH);
    delay(DT_RESULT_HOLD_MS);
    ledSet(DT_LED_IDLE);
  }

  // Don't re-fire while the finger is still down.
  uint32_t lifted = millis() + 5000;
  while (millis() < lifted && Sensor.genImg() == 0) delay(100);
}
