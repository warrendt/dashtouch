# Requirements: Dashtouch for macOS

**Defined:** 2026-12-15 · **Core value:** Reduce wrong-field password entry while retaining fingerprint unlock.

## v1 Requirements

### Wrong-field safety gate (Phase 1, overriding the original skeleton order)

- [x] **SAFE-01**: The helper permits verified matches only with fresh secure input and a recognised foreground authentication process. Unknown evidence, ordinary apps and errors deny.
- [x] **SAFE-02**: Withhold denied replies. Updated firmware rechecks through the helper before each small chunk and Return. Stop on changed focus, pause, invalid responses or timeout and wipe the pending text.
- [x] **SAFE-03**: A refused valid match consumes its counter. Explain local refusals without secrets. Preserve existing authentication, replay, reconnect and naming PAUSE behaviour.
- [x] **SAFE-04**: Prove decisions and stop paths with synthetic data, compile the board with a dummy key, and document old-board limits, remaining focus risks and manual flashing. No live checks or flashing.

### Read-only app skeleton

- [x] **MENU-01**: The user can launch a macOS 15+ accessory app, open a native menu from a shape-changing template icon, refresh, open Settings or About, and quit the app independently of the helper.
- [x] **STAT-01**: The user sees separate device and sensor readings from loopback `GET /api/status`, including alternate helper ports, disconnected and indeterminate states, without the app requesting credentials or tokens.
- [x] **STAT-02**: The user sees checking, fresh, unavailable and stale states, a last-success time when available and a recovery action. Refresh updates the open card without discarding good data.
- [x] **PREF-01**: The user can open and refocus one native Settings window with toolbar panes General, Integrations, Advanced and About, grouped Forms and restored selection. About targets the same window.
- [x] **TEST-01**: A developer can run deterministic unit tests for endpoint selection, transport and decoding, state transitions, menu structure/actions and Settings routing without hardware, live helper, real Keychain or personal preferences. Isolated light/dark evidence covers the UI.

### Password

- [x] **PASS-01**: The user can confirm a masked entry in a SwiftUI `SecureField` and write directly to the helper-compatible generic-password item for the correct board, without exposing the value via logs, output, arguments, network or files. Missing or ambiguous identity blocks the write.
- [x] **PASS-02**: The user gets a clear success, denial or failure result. Cancellation and failure leave other items untouched. Prove create/update and helper compatibility using only fakes or isolated dummy items, including cache delay and access failures.

### Fingers

- [x] **FING-01**: The user sees the enrolled count and can enrol a free slot with first touch, lift, second touch, confirmed completion and recovery for full, failed, interrupted or timed-out attempts.
- [x] **FING-02**: The user can see named and unnamed occupied slots and assign or rename a label through the helper, with matching paused during editing and resumed on exit.
- [x] **FING-03**: A destructive confirmation identifies the finger to delete. The app verifies removal from the refreshed board index before reporting success.

### Login and delivery

- [x] **AUTO-01**: The user can enable or disable `com.dashtouch.helper` at login, distinguish current registration from future startup, retain any serial-port pin and recover from partial changes.
- [x] **AUTO-02**: The helper removes only its own verified plist after unloading and retains its configured serial-port pin across reinstall and simulated login.
- [x] **AUTO-03**: Menu-app autostart is a separate, off-by-default choice with fake-only registration tests until the signed phase.
- [x] **DIST-01**: The user receives a Developer ID signed, notarised app with evidence of signature, notarisation and installation checks in an isolated environment.
- [x] **DIST-02**: A relocatable, verified helper and its dependencies ship with the app. Updates retain the existing data, Keychain and login job contracts without relying on a checkout.
- [x] **DIST-03**: The signed app offers separately confirmed, off-by-default menu-app registration and accurately reports approval or failure. Tests use only fakes.

All system/data changes follow spec §9: preview scope without displaying secrets, confirm once, serialise operations, show result and refresh. Tests and evidence must follow [project constraints](PROJECT.md).

## Deferred

No additional feature commitments. Keep existing setup, pairing and recovery paths available.

## Traceability

| Requirement | Phase | Status |
|-------------|-------|--------|
| SAFE-01 | Phase 1 | Complete |
| SAFE-02 | Phase 1 | Complete |
| SAFE-03 | Phase 1 | Complete |
| SAFE-04 | Phase 1 | Complete |
| MENU-01 | Phase 2 | Complete |
| STAT-01 | Phase 2 | Complete |
| STAT-02 | Phase 2 | Complete |
| PREF-01 | Phase 2 | Complete |
| TEST-01 | Phase 2 | Complete |
| PASS-01 | Phase 3 | Complete |
| PASS-02 | Phase 3 | Complete |
| FING-01 | Phase 4 | Complete |
| FING-02 | Phase 4 | Complete |
| FING-03 | Phase 4 | Complete |
| AUTO-01 | Phase 5 | Complete |
| AUTO-02 | Phase 5 | Complete |
| AUTO-03 | Phase 5 | Complete |
| DIST-01 | Phase 6 | Complete |
| DIST-02 | Phase 6 | Complete |
| DIST-03 | Phase 6 | Complete |

Coverage: 20/20 v1 requirements mapped exactly once in the [roadmap](ROADMAP.md).
