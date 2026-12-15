---
phase: "02"
slug: native-app-skeleton-and-tests
status: validated
nyquist_compliant: true
wave_0_complete: true
created: "2026-12-15"
---

# Phase 2 validation · isolated evidence

XCTest runs against the local Swift package under `macos/`. The runner redirects HOME, CFFIXED_USER_HOME, TMPDIR, caches, scratch build and module output into private external scratch. Tests use no live helper, account preferences, device, Keychain or signed-in GUI. The new brief separately authorised one read-only loopback check outside the test suite.

| Requirements | Future verification |
|---|---|
| MENU-01 | Menu model, native command order, key equivalents, icon shape and quit isolation |
| STAT-01 | Strict loopback selection, rejecting redirects, synthetic current/old payloads, malformed data, denial, pause and capability semantics |
| STAT-02 | Fake clock and delayed replies prove coalescing, stale retention, local timestamp, recovery and timer cancellation |
| PREF-01 | In-memory preferences, route and window spies prove single instance, selection restoration, title and About behaviour |
| TEST-01 | Targeted tests per task, complete suite per wave, synthetic offscreen light/dark renders of menu content and four panes |

## Per-task verification map

Both waves are complete. The runner, fakes and render harness live under `macos/`. The checks below ran as part of the full suite or bundle verification.

| Plan / task | Planned selection in `macos/check.sh` | Failure signal |
|---|---|---|
| 02-01 / 1 | MenuTests | Missing card, incorrect disconnected state or Quit affecting the helper |
| 02-01 / 2 | StatusTests | Disallowed request, arbitrary text exposure or false safety indication |
| 02-01 / 3 | RefreshTests | Lost readings, stale overwrite, wrong timestamps or polling after close |
| 02-02 / 1 | SettingsRouteTests | Duplicate windows or missing activation |
| 02-02 / 2 | PaneTests | Wrong menu order, pane, sizing, selection or shared refresh behaviour |
| 02-02 / 3 | bundle, then all | Invalid metadata, missing image, failing render review or suite failure |

All 22 Swift cases passed, including both appearance checks. The separate helper suite passed 270 tests. The bundle runner validated 34 fresh renders. See [verification](02-VERIFICATION.md) for paths and limits.
