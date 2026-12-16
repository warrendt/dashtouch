---
phase: 05-helper-at-login
status: passed
verified: 2026-12-16
score: 3/3
---

# Phase 5 verification · fake services and temporary homes

The two plans passed within the [audited scope](05-PLAN-AUDIT.md). All paths below refer to the external `phase5/` evidence directory. No service command, simulator, desktop launch, hardware or live Keychain was used in verification.

| Requirement | Observed result |
|---|---|
| AUTO-01 | The recording Swift fake observed zero inspections or writes during passive launch, opening Settings, menu polling and refresh. Explicit status inspection reads both facts. Cancel and stale previews do not apply. A confirmed change dispatches once and reconciles both facts on success, nonzero exit, timeout or failure. See `audit/swift-startup-cases.txt` and `swift-tests.txt`. |
| AUTO-02 | Temporary plist fixtures and fake service responses cover simulated login after disable and re-enable, active port preservation, an explicit replacement port, failure after file creation, failed unload, unsafe files and replacement during unload. An unknown lookup never proves absence. See `audit/helper-checks.txt` and `helper-tests.txt`. |
| AUTO-03 | The unsigned app offers no production registration adapter. Off-by-default, independent confirmation, registration failure and removal were checked through the fake `MainAppLoginItem`. Real opt-in registration is deferred. |

`evidence-check.txt` confirms 89 Swift cases, 346 helper cases and 92 checksum-verified PNGs, including 14 new Startup renders. `build.log`, `architecture.txt` and `macho.txt` record the unsigned arm64 build. The requested read-only directory listings and helper-plist SHA-256 values were identical before and after. Those private snapshots are outside Git.

This is not a real login test. Unfamiliar service output fails closed. File validation can detect changes before an operation, but cannot exclude every race with unrelated external editors. The local bridge pins a checkout launcher, not a distributable helper. Its machine-specific resource must be replaced for distribution.
