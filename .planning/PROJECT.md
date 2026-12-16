# Dashtouch for macOS

## What This Is

A native macOS 15+ menu-bar companion to the existing Dashboard Touch helper. Someone with a paired board should be able to check the device and sensor, update the stored Mac password, enrol and name fingers, and manage the helper at login without Terminal or a browser.

## Core Value

Keep fingerprint unlock useful while reducing wrong-field entry. Require secure input and a recognised foreground authentication surface, then recheck throughout typing. A foreground snapshot cannot bind a USB keyboard to one field. Show refusals separately from a stopped helper, unplugged board or unresponsive sensor.

## Requirements

### Validated

- The Python daemon owns the serial connection and serves status, enrolment and label operations on loopback. See [helper research](research/SUMMARY.md) for the source and test boundaries.
- The CLI and daemon share a board-specific generic-password item. The helper has a per-user LaunchAgent.

### Active

- [x] First: soft helper gate and firmware interruption with [fake-only verification](phases/01-safety-gate/01-VERIFICATION.md) and a dummy-key build.
- [x] Read-only menu, live status card, Settings shell and [isolated tests](phases/02-native-app-skeleton-and-tests/02-VERIFICATION.md).
- [x] Confirmed direct Keychain update with [mock-only verification](phases/03-password-storage/03-VERIFICATION.md).
- [x] Guided enrolment, naming and deletion with [fake-only verification](phases/04-finger-enrolment-and-names/04-VERIFICATION.md).
- [x] Helper autostart with [isolated launch-service and simulated login verification](phases/05-helper-at-login/05-VERIFICATION.md).
- [x] Developer ID signed, notarised and stapled arm64 distribution with [release evidence](phases/06-distribution/06-VERIFICATION.md).

### Out of Scope

- Replacing the daemon, taking the serial port from it, changing pairing, changing the macOS account password, or removing existing fallback clients. CCID/PIV is a separate research question.
- Web-only extras such as debug history, firmware preferences and update checks require separate scope. The first release replaces the workflows named above.

## Context and constraints

The Phase 6 brief authorises local Developer ID signing and notarisation only with existing credentials. Stop for any Apple account, certificate or agreement blocker. No installation, real job operations, hardware or public distribution. Keep work on `yd-esp32-s3`, local commits only. No push, merge, force-push or branch deletion. Use the configured planner role. Keep the [shared design spec](../docs/design/MACOS-UI-SPEC.md) verbatim.

For development and verification, use synthetic inputs, mock services and isolated storage. No real passwords or notary secrets, signed-in GUI automation, writes in the user's home, paid resources or Apple agreements. Use the brief's external scratch directory for all temporary files, build products, test output and screenshots. Keep machine paths and run reports out of Git. A release prerequisite that cannot be met under these rules is a blocker, not permission to proceed.

## Key Decisions

| Decision | Rationale | Status |
|---|---|---|
| Soft gate in the helper, checkpoints on the board | Block unsupported surfaces and stop subsequent chunks on focus loss. Accept residual risk from field changes and already-issued input. | Owner decision, 15 Dec 2026 13:35 SAST |
| Native AppKit menu with SwiftUI card and panes | Shared spec §§3–4; native keyboard commands and one Settings window | Required |
| Retain the helper as sole hardware and label owner | Avoid serial contention and racing its label normalisation/pruning | Required |
| Resolve the actual board account before any write | The daemon now publishes its effective serial. Confirm the full account and recheck before dispatch. | Implemented, mock verified |
| Treat registration separately from plist presence | Current runtime and next-login configuration can disagree | Implemented, fake verified |
| Keep the menu app off at login by default | The helper can run on its own. Menu startup is a separate opt-in. | Signed adapter implemented, tested through fakes |

Last updated: 2026-12-16, Phase 6 local distribution verified.
