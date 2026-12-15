#pragma once
// Hardware configuration. Everything here is safe to commit.

// --- Sensor UART pins ------------------------------------------------
// GPIO 5 (TX), GPIO 16 (RX), and GPIO 8 (WAKEUP) are free on the
// YD-ESP32-S3 (ESP32-S3-WROOM-1-N16R8) as well as the Adafruit QT Py
// ESP32-S3 — they avoid USB (GPIO 19/20), Octal PSRAM (GPIO 35-37),
// and strapping pins.
// Wire the sensor's yellow (TXD) lead to RX (GPIO 16) and brown (RXD)
// to TX (GPIO 5).
//
// If fp_loopback shows your board's TX pad flooding zeros (one known
// QT Py unit does this), swap the two values below — and only then.
#define DT_FP_TX_PIN 5
#define DT_FP_RX_PIN 16

#define DT_UART_BAUD 57600

// --- On-board status RGB LED (WS2812B) -------------------------------
// YD-ESP32-S3 (VCC-GND N16R8) wires its WS2812B to GPIO 48 (note: the
// PCB's "RGB" solder jumper pad next to the LED must be bridged to
// enable GPIO 48 control; some clone revisions use GPIO 38 instead).
// Adafruit QT Py defines PIN_NEOPIXEL (39) and NEOPIXEL_POWER (38) in
// its board variant; led.cpp prefers the variant's PIN_NEOPIXEL when
// present and falls back to DT_NEOPIXEL_PIN otherwise.
#ifndef DT_NEOPIXEL_PIN
#define DT_NEOPIXEL_PIN 48
#endif

// --- Behavior --------------------------------------------------------
#define DT_POLL_MS 150          // GenImg poll cadence while idle
#define DT_RESULT_HOLD_MS 1200  // how long match/no-match colors linger
#define DT_PRESS_ENTER 1        // factory default only — the NVS-stored
                                 // press_enter setting wins once set (see
                                 // settings.cpp)

// --- Finger detection ------------------------------------------------
// Default: poll the sensor itself (works on every module, no extra
// wiring assumptions). Optional: gate polling on the WAKEUP line (blue
// lead on A3) — set DT_USE_WAKEUP_PIN 1 and pick the polarity your
// module actually idles at. One known module idles at the "active"
// level, which makes the pin useless — polling is the safe default.
#define DT_USE_WAKEUP_PIN 0
#define DT_WAKEUP_PIN 8         // pad labeled A3
#define DT_WAKEUP_ACTIVE LOW    // level meaning "finger present"

#define DT_MIN_SLOT 1
#define DT_MAX_SLOT 200

// Project version, compiled in. One repo, one version — this must match
// helper/dashtouch_helper/__init__.py's __version__ (and version.json,
// which stays in sync with it). Update all three together.
#define DT_FW_VERSION "0.1.0"
