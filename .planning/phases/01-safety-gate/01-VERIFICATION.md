---
phase: 01-safety-gate
status: passed
verified: 2026-12-15
score: 4/4
---

# Phase 1 verification · isolated checks

**Result:** Passed the scope authorised in the second brief. This verifies the implementation with fakes and a compile-only image. It does not verify a live unlock, actual focus behaviour, timing on a physical board or installation.

| Requirement | Observed evidence |
|---|---|
| SAFE-01 | The helper tests exercise each allowed path with secure input on and off, lookalike paths, changing identity, missing data and failed native lookups. The native adapter ran only with fake primitives. SDK declaration and export checks are static. |
| SAFE-02 | Helper and host firmware tests agree on a synthetic continuation vector. Fakes cover interruption before output, between chunks, before Return, pause, replay, invalid replies, expiry and wraparound. The held-finger test requires an explicit lift to rearm. |
| SAFE-03 | A refused event consumes its counter. Fake status, log and ring cases distinguish refusals from timeouts. New attempts, missed touches, enrolment and reconnect reset the indication. Naming PAUSE still refreshes and auto-resumes. |
| SAFE-04 | 270 helper tests and 40 firmware host assertions passed. An isolated ESP32-S3 3.3.13 build with the public example header linked successfully. The final sketch uses 437,626 bytes of program storage and 56,236 bytes of global data. No upload. |

Evidence relative to the external scratch root: `phase1b/helper-suite.txt`, `phase1b/firmware-tests.txt`, `phase1b/firmware-contract.txt`, `phase1b/compile.log`, `phase1b/compiled-inputs.sha256`, `phase1b/phase-1-audit.txt`, `phase1b/flash-handoff.md`. Never upload the example-key build.

The [security note](../../../docs/security.md) explains why secure input in Terminal does not establish local sudo, why a process can contain several fields, and why already-approved input cannot be recalled. The [protocol](../../../docs/protocol.md) records the old-board preflight-only path and new-board stop on a missing approval. Deployment remains with the owner.
