---
phase: 01-safety-gate
plan: "01"
status: complete
subsystem: auth
tags: [macos, helper, serial, safety]
requires: []
provides:
  - Process and secure-input checks before encrypted release
  - Event-bound continuation checks and local refusal feedback
affects: [01-02, native-status]
tech-stack:
  added: []
  patterns: [injectable native evidence, fixed monotonic deadline, fake-only tests]
key-files:
  created: [helper/dashtouch_helper/safety_gate.py, helper/tests/test_safety_gate.py, helper/tests/ring_harness.cjs]
  modified: [helper/dashtouch_helper/daemon.py, helper/dashtouch_helper/protocol.py, helper/dashtouch_helper/serial_link.py, helper/tests/conftest.py, helper/tests/test_daemon.py, helper/web/app.js]
key-decisions:
  - Require positive secure input and an unchanged PID and exact system path on consecutive reads.
  - Treat gate=1 only as capability. Never create continuation state from a challenge alone.
requirements-completed: [SAFE-01, SAFE-02, SAFE-03, SAFE-04]
actuals:
  tokens: 10140
  tasks: 3
  commits: 11
  plan_head_before: b9d2a22b326fcdb3acea8be9ba679b6a2c540adf
  plan_head_after: cc37c77bb657f2d1b7668e61fe5b19d8c6c4d242
duration: 5min
completed: 2026-12-15
---

# Phase 1 Plan 01: Helper safety gate Summary

The helper consumes verified events before checking secure input and foreground identity. It rechecks before sending and on every continuation, without retaining another credential in pending state.

## Work and verification

1. `19e4265` → `921c93c`: isolated live dependencies and enforced preflight. Four failing cases reproduced unrestricted release. The 84-check tracer passed twice.
2. `addf365` → `cdb6de6`: the previously unanswered synthetic challenge now matches the independent HMAC vector. Replays, pause, changed focus, expiry and session resets revoke the pending match. 114 checks passed including serial framing.
3. `1e722c2` → `cc37c77`: reproduced stale refusal, missing ring feedback and diagnostic leakage. Tested status and history handlers without sockets and ran the real ring logic in an inert Node context. Final targeted run: **138 passed** across safety gate, daemon, protocol and serial tests.

Evidence is external under `phase1b/helper-targeted.txt` and `phase1b/tdd-evidence/01-01/`. The measured commit range includes five parallel firmware/documentation commits; six commits belong to this plan. Token estimate uses only the helper diff.

## Status contract

`gate` is a Boolean, initially false. `match_denial` is null or `secure_input_off`, `unsupported_focus`, `unavailable`, `paused`, `stopped`. A local reason survives the board timeout or interruption. A fresh touch, enrolment, boot or reconnect clears it. `paused` remains the board-reported flag. A local pause request also vetoes release before acknowledgement. `last_match` is cleared on refusal or abort.

## Deviations from Plan

- [Rule 2] Tightened `serial_link.py` framing in `cdb6de6`: stripping whitespace or accepting a timed-out prefix could make malformed input look valid.
- Used the coordinator's scratch-backed red/green evidence and targeted verification. The coordinator owns the full helper suite, planning state and rollout. Context7 quota was exhausted; checked local SDK declarations and exports instead.

## Limits

No live macOS, Keychain, GUI or board verification. Secure input is global. The process checks cannot establish which field has focus or whether Terminal is running local sudo. Focus can change after approval. Old firmware cannot interrupt output after handoff. No rollout performed.

## Self-Check: PASSED

All nine helper files and all six task commits verified. The helper diff passed the whitespace check.

`ad703ae` additionally clears stale denial state when the board reports a fresh `NO_MATCH` without a preceding `TOUCH`. The full isolated helper run passed 270 cases (`phase1b/helper-suite.txt`).
