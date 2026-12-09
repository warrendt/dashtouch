#pragma once
// Hardware configuration. Everything here is safe to commit.

// --- Sensor UART pins ------------------------------------------------
// GPIO 5 (TX) and GPIO 16 (RX) are free on both the Adafruit QT Py
// ESP32-S3 and the generic ESP32-S3-WROOM-1-N16R8. They are not USB
// (GPIO 19/20), not OPI PSRAM (GPIO 35–37), and not ESP32-S3 strapping
// pins. Defaults follow the QT Py silkscreen: we transmit on the pad
// labeled TX (GPIO 5) and receive on the pad labeled RX (GPIO 16).
//
// Wire the sensor's yellow (TXD) lead to RX and brown (RXD) to TX.
//
// If fp_loopback shows your board's TX pad flooding zeros (one known
// QT Py unit does this), swap the two values below — and only then.
#define DT_FP_TX_PIN 5
#define DT_FP_RX_PIN 16

#define DT_UART_BAUD 57600

// --- Status NeoPixel -------------------------------------------------
// Generic ESP32-S3-N16R8 / DevKitC-1 clones put a WS2812 on GPIO 48.
// Some revisions (and some silkscreens) wire it to GPIO 38 instead —
// change DT_NEOPIXEL_PIN to 38 if the on-board LED never lights.
//
// Adafruit QT Py ESP32-S3 already defines PIN_NEOPIXEL (GPIO 39) and
// NEOPIXEL_POWER (GPIO 38, which must be driven HIGH). led.cpp uses
// the variant's PIN_NEOPIXEL when it exists, and does not define
// NEOPIXEL_POWER on the generic board (GPIO 38 may *be* the LED).
#ifndef DT_NEOPIXEL_PIN
#define DT_NEOPIXEL_PIN 48  // some N16R8 revisions: 38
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
// lead — GPIO 8, the QT Py pad labeled A3) — set DT_USE_WAKEUP_PIN 1
// and pick the polarity your module actually idles at. One known module
// idles at the "active" level, which makes the pin useless — polling is
// the safe default.
#define DT_USE_WAKEUP_PIN 0
#define DT_WAKEUP_PIN 8         // QT Py pad A3; GPIO 8 on the N16R8 header
#define DT_WAKEUP_ACTIVE LOW    // level meaning "finger present"

#define DT_MIN_SLOT 1
#define DT_MAX_SLOT 200

// Project version, compiled in. One repo, one version — this must match
// helper/dashtouch_helper/__init__.py's __version__ (and version.json,
// which stays in sync with it). Update all three together.
#define DT_FW_VERSION "0.1.0"
