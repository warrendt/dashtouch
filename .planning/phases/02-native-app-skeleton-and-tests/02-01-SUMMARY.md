---
phase: 02-native-app-skeleton-and-tests
plan: "01"
status: complete
subsystem: macos
requires: []
provides: [Read-only status client, Shared refresh store, Accessory and native status menu]
affects: [02-02]
requirements-completed: [STAT-01, STAT-02]
---

# Wave 1: native menu and status

The Swift package separates the accessory entry point from the menu, display model, loopback client and observable store. The initial native menu has one hosted SwiftUI card plus Refresh and Quit; the window routes follow in 02-02. The status client accepts only the helper's literal loopback link, defaults only on absence and ignores unrelated data. An older helper cannot make the card claim that typing is safe.

**Evidence:** 16 XCTest cases passed with synthetic inputs in `phase2/logs/wave1-tests.txt`. The offscreen fixture rendered 13 card states in two appearances. The first size check assumed every state exceeded 50 pt; the two-line checking card fits in 47 pt. The revised check compares the real fitting height and the compact minimum. Light appearance contrast was adjusted after inspecting rendered pills. `phase2/live-status.txt` records the separately authorised single read through the production client. It decoded a connected device without affirmative checkpoint capability. No raw response was retained.

This is evidence for the API and offscreen views, not a test of live menu tracking, actual focused fields or hardware. The helper suite passed separately (270 cases).
