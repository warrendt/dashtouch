---
phase: 02-native-app-skeleton-and-tests
status: passed
verified: 2026-12-15
score: 5/5
---

# Phase 2 verification · read-only app

Both plans passed within the authorised isolated build and offscreen scope. Evidence paths below are relative to the external `phase2/` directory.

| Requirement | Result |
|---|---|
| MENU-01 | Native menu tests exercise order, shortcuts, the four icon shapes, single hosting view, live resize and app-only Quit dispatch. The assembled bundle sets LSUIElement and has an unsigned arm64 entry point targeting macOS 15. |
| STAT-01 | Fake link, transport and decode tests cover port discovery, redirects, malformed data, unknown sensor readings and absent or unrecognised policy signals. The production client also decoded one separately authorised loopback response. No payload or device identifiers are saved. |
| STAT-02 | Controlled completions verify coalescing, unavailable → fresh → stale → recovery, last-success time, polling cancellation and delayed results. Closing the menu preserves a manual re-check that joined an automatic tick. |
| PREF-01 | Window spies and an invisible native toolbar controller verify activation ordering, single-instance reuse, pane selection, window sizing, title, About and shared Re-check. Selection survives close/reopen in the same process. |
| TEST-01 | 22 XCTest cases and 270 existing helper cases passed. 34 PNGs cover 13 status states plus four Settings pane bodies in light and dark. Each image was decoded and checked for content; paired appearances differ. |

See `swift-tests.txt`, `helper-tests.txt`, `build.log`, `macho.txt`, `live-status.txt`, `renders/SHA256SUMS` and `evidence-check.txt`. Repeat the isolated checks with [the runner](../../../macos/README.md). The native menu chrome, OS window focus and launching the unsigned app were not exercised on the signed-in desktop. Offscreen renders use synthetic data, not the live reading. No signing, notarisation, hardware actions, password entry or write API was involved.
