---
phase: 02-native-app-skeleton-and-tests
plan: "02"
status: complete
subsystem: macos
requires: [02-01]
provides: [Toolbar Settings, About route, Unsigned local app, Offscreen evidence]
affects: [03-password-storage, 04-finger-enrolment-and-names, 05-helper-at-login]
requirements-completed: [MENU-01, PREF-01, TEST-01]
---

# Wave 2: Settings, About and local assembly

`SettingsController` activates the accessory before presenting its single retained toolbar window. Selection is process-local. General describes the refresh schedule, Integrations shares the status store, Advanced shows sanitised read-only diagnostics, and About reads the version and build from the bundle. Native Settings and About commands route to the same controller.

The refresh tests exposed a request-lifetime edge case: an explicit Re-check joining an automatic tick was cancelled at menu close. The store now keeps the joined request alive while ending visible-only polling. The test reproducer and results are in `phase2/tdd-evidence/refresh-join-red.log` and `phase2/logs/all.txt` outside Git.

**Result:** All 22 Swift tests and 270 helper tests passed. `phase2/build.log` records assembly and inspection of the unsigned local bundle. `phase2/renders/SHA256SUMS` covers 13 status states and four pane bodies in light and dark appearances. The tests render offscreen with synthetic inputs and exercise actual AppKit pane navigation without showing a window. They do not verify live interaction or distribution.

**Implementation notes:** `c46866f` prepared the assembly runner and metadata; `9c77109` delivered pane routing, content, native menu commands and shared refresh tests. No Phase 3 functionality was added.
