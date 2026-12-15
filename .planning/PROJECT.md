# Dashtouch for macOS

## What This Is

A native macOS 15+ menu-bar companion to the existing Dashboard Touch helper. Someone with a paired board should be able to check the device and sensor, update the stored Mac password, enrol and name fingers, and manage the helper at login without Terminal or a browser.

## Core Value

Prevent a fingerprint match from putting a Mac password into the wrong field. A helper can withhold a reply, but a foreground snapshot cannot bind a USB keyboard to one field. When that guarantee is missing, keep password typing blocked. The menu should then distinguish a stopped helper from an unplugged board or an unresponsive sensor.

## Requirements

### Validated

- The Python daemon owns the serial connection and serves status, enrolment and label operations on loopback. See [helper research](research/SUMMARY.md) for the source and test boundaries.
- The CLI and daemon share a board-specific generic-password item. The helper has a per-user LaunchAgent.

### Active

- [ ] First: fail-closed helper gate with fake-only proof, including the limits of macOS focus signals and USB keyboard delivery.
- [ ] Next: read-only menu, live status card, Settings shell and isolated tests.
- [ ] Direct Keychain update, guided enrolment and naming, and reliable helper autostart.
- [ ] Developer ID signed and notarised distribution with verifiable release evidence.

### Out of Scope

- Replacing the daemon, taking the serial port from it, changing firmware or pairing, changing the macOS account password, or removing existing fallback clients. CCID/PIV is a separate research question.
- Web-only extras such as debug history, firmware preferences and update checks require separate scope. The first release replaces the workflows named above.

## Context and constraints

The 15 December 2026 brief authorises planning only. Keep work on `yd-esp32-s3`, local commits only. No push, merge, force-push or branch deletion. Leave execution stopped until separately requested. Use the configured planner role. Keep the [shared design spec](../docs/design/MACOS-UI-SPEC.md) verbatim; record app choices in planning.

For development and verification, use synthetic inputs, mock services and isolated storage. No real passwords or notary secrets, signed-in GUI automation, writes in the user's home, paid resources or Apple agreements. Use the brief's external scratch directory for all temporary files, build products, test output and screenshots. Keep machine paths and run reports out of Git. A release prerequisite that cannot be met under these rules is a blocker, not permission to proceed.

## Key Decisions

| Decision | Rationale | Status |
|---|---|---|
| Enforce in the helper, even when the app is absent | Only the helper can withhold the response before the board starts typing. Neither secure input nor foreground identity guarantees the destination through delivery. | Required; no permissive fallback |
| Native AppKit menu with SwiftUI card and panes | Shared spec §§3–4; native keyboard commands and one Settings window | Required |
| Retain the helper as sole hardware and label owner | Avoid serial contention and racing its label normalisation/pruning | Required |
| Resolve the actual board account before any write | The status response omits the CLI serial override | Open for password phase |
| Treat registration separately from plist presence | The current uninstall path and status row can disagree | Open for login phase |

Last updated: 2026-12-15, initial planning.
