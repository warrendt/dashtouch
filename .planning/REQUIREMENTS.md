# Requirements: Dashtouch for macOS

**Defined:** 2026-12-15 · **Core value:** Prevent wrong-field password entry before adding the native interface.

## v1 Requirements

### Wrong-field safety gate (Phase 1, overriding the original skeleton order)

- [ ] **SAFE-01**: The helper independently refuses a match unless secure event input is active and the frontmost process is a verified system authentication surface in the correct session. Missing, stale, changed or unsupported evidence, ordinary apps and ambiguous prompts all deny.
- [ ] **SAFE-02**: The helper withholds the password response before encryption and serial delivery on denial. A secure-input flag plus process identity is insufficient to bind a USB keyboard to the intended field throughout typing. Keep unproven paths blocked, including Terminal without verified local sudo and destination binding. No retry, queued release, opt-out or app dependency.
- [ ] **SAFE-03**: A denied valid match is consumed without reporting successful delivery. Users can distinguish a local refusal from a successful match without exposing credentials, field content or raw events. Existing authentication, replay and reconnect rules remain intact.
- [ ] **SAFE-04**: Deterministic fake-only tests cover the decision matrix, disappearing or changing focus, timing, transport silence, no secret output, regression cases and the limit after handoff. Document the consequence for previously working HID typing before enabling any release.

### Read-only app skeleton

- [ ] **MENU-01**: The user can launch a macOS 15+ accessory app, open a native menu from a shape-changing template icon, refresh, open Settings or About, and quit the app independently of the helper.
- [ ] **STAT-01**: The user sees separate device and sensor readings from loopback `GET /api/status`, including alternate helper ports, disconnected and indeterminate states, without the app requesting credentials or tokens.
- [ ] **STAT-02**: The user sees checking, fresh, unavailable and stale states, a last-success time when available and a recovery action. Refresh updates the open card without discarding good data.
- [ ] **PREF-01**: The user can open and refocus one native Settings window with toolbar panes General, Integrations, Advanced and About, grouped Forms and restored selection. About targets the same window.
- [ ] **TEST-01**: A developer can run deterministic unit tests for endpoint selection, transport and decoding, state transitions, menu structure/actions and Settings routing without hardware, live helper, real Keychain or personal preferences. Isolated light/dark evidence covers the UI.

### Password

- [ ] **PASS-01**: The user can confirm a masked entry in a SwiftUI `SecureField` and write directly to the helper-compatible generic-password item for the correct board, without exposing the value via logs, output, arguments, network or files. Missing or ambiguous identity blocks the write.
- [ ] **PASS-02**: The user gets a clear success, denial or failure result. Cancellation and failure leave other items untouched. Prove create/update and helper compatibility using only fakes or isolated dummy items, including cache delay and access failures.

### Fingers

- [ ] **FING-01**: The user can enrol a free slot with first touch, lift, second touch, confirmed completion and recovery for full, failed, interrupted or timed-out attempts.
- [ ] **FING-02**: The user can see named and unnamed occupied slots and assign or rename a label through the helper, with matching paused during editing and resumed on exit.

### Login and delivery

- [ ] **AUTO-01**: The user can enable or disable `com.dashtouch.helper` at login, distinguish current registration from future startup, retain any serial-port pin and recover from partial changes.
- [ ] **DIST-01**: The user receives a Developer ID signed, notarised app with evidence of signature, notarisation and installation checks in an isolated environment.

All system/data changes follow spec §9: preview scope without displaying secrets, confirm once, serialise operations, show result and refresh. Tests and evidence must follow [project constraints](PROJECT.md).

## Deferred

No additional feature commitments. Keep existing setup, pairing and recovery paths available.

## Traceability

| Requirement | Phase | Status |
|-------------|-------|--------|
| SAFE-01 | Phase 1 | Pending |
| SAFE-02 | Phase 1 | Pending |
| SAFE-03 | Phase 1 | Pending |
| SAFE-04 | Phase 1 | Pending |
| MENU-01 | Phase 2 | Pending |
| STAT-01 | Phase 2 | Pending |
| STAT-02 | Phase 2 | Pending |
| PREF-01 | Phase 2 | Pending |
| TEST-01 | Phase 2 | Pending |
| PASS-01 | Phase 3 | Pending |
| PASS-02 | Phase 3 | Pending |
| FING-01 | Phase 4 | Pending |
| FING-02 | Phase 4 | Pending |
| AUTO-01 | Phase 5 | Pending |
| DIST-01 | Phase 6 | Pending |

Coverage: 15/15 v1 requirements mapped exactly once in the [roadmap](ROADMAP.md).
