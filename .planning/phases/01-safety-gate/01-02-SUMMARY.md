---
phase: 01-safety-gate
plan: "02"
subsystem: firmware
status: complete
tags: [esp32, hid, interruption]
requires: []
provides: [Event-bound interruption gate, fake host tests]
affects: [helper, SAFE-02, SAFE-03, SAFE-04]
actuals:
  tokens: 7108
  tasks: 2
  commits: 8
plan_head_before: 921c93cf9ef9c9327053d39b6b2241490b2a550d
plan_head_after: c07a2c838173753d06d06bcfac0c8c44b46d5499
tech-stack:
  added: [CommonCrypto for macOS host tests only]
  patterns: [Shared gate with injected clock and serial peer]
key-files:
  created: [firmware/dashtouch/typing_gate.h, firmware/tests/typing_gate_test.cpp]
  modified: [firmware/dashtouch/dashtouch.ino, firmware/dashtouch/link.cpp, firmware/dashtouch/link.h]
key-decisions:
  - Validate every decrypted byte before output and fail closed on queued input before each write.
duration: 4min
completed: 2026-12-15
---

# Phase 1 Plan 02: Firmware interruption gate Summary

The existing local match now requires a fresh authenticated approval for each two-byte chunk and separately for Return. PAUSE aborts the event; resume permits only a new scan.

## Tasks and evidence

1. `dcdf1e8` caught direct keyboard printing. `bb51d5b` routed output through the gate. All five initial checks passed twice.
2. `66d7c86` exposed unacknowledged pause and queued-input failures. `c07a2c8` fixed both, bounded framing and tested pause expiry across clock wrap. All 38 host checks passed, also with warnings as errors.

Both targeted failures received `RED_EVIDENCE_OK`. The coordinator holds `phase1b/firmware-tests.txt` and `phase1b/tdd-evidence/01-02/`. The measured range includes four concurrent commits outside this task.

## Deviations from Plan

The classifier ran from scratch because it rejects repository symlinks pointing outside the checkout. The coordinator owns the isolated example-header compile and shared planning updates. SAFE-04 still needs that compile result.

## Limits

No board build, hardware, real credentials or flash in this run. Fakes exercise the gate, not USB delivery or board crypto. Zero and repeated challenges are rejected; the random source exposes no error result. A focus change after approval can still redirect authorised input. Earlier output cannot be recalled.

## Self-Check: PASSED

All five firmware files and four task commits verified. Firmware diff whitespace check passed.
