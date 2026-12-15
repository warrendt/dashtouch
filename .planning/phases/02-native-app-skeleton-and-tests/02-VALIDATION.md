---
phase: "02"
slug: native-app-skeleton-and-tests
status: draft
nyquist_compliant: false
wave_0_complete: false
created: "2026-12-15"
---

# Phase 2 validation strategy · planned only

Use XCTest with a local Swift package under `macos/`. On future authorisation, verify compiler and test prerequisites first. Redirect HOME, CFFIXED_USER_HOME, TMPDIR, caches, scratch build and module output into private external scratch. Stop if isolation is unavailable. No live helper, account preferences, device, Keychain, GUI automation, signing or paid services.

| Requirements | Future verification |
|---|---|
| MENU-01 | Menu model, native command order, key equivalents, icon shape and quit isolation |
| STAT-01 | Strict loopback selection, rejecting redirects, synthetic current/old payloads, malformed data, denial, pause and capability semantics |
| STAT-02 | Fake clock and delayed replies prove coalescing, stale retention, local timestamp, recovery and timer cancellation |
| PREF-01 | In-memory preferences, route and window spies prove single instance, selection restoration, title and About behaviour |
| TEST-01 | Targeted tests per task, complete suite per wave, synthetic offscreen light/dark renders of menu content and four panes |

## Per-task verification map

All six checks are pending. Wave 1 task 1 supplies the package, fakes and isolated check runner; prior to that the runner and targets do not exist.

| Plan / task | Planned selection in `macos/check.sh` | Failure signal |
|---|---|---|
| 02-01 / 1 | MenuTests | Missing card, incorrect disconnected state or Quit affecting the helper |
| 02-01 / 2 | StatusTests | Disallowed request, arbitrary text exposure or false safety indication |
| 02-01 / 3 | RefreshTests | Lost readings, stale overwrite, wrong timestamps or polling after close |
| 02-02 / 1 | SettingsRouteTests | Duplicate windows or missing activation |
| 02-02 / 2 | PaneTests | Wrong menu order, pane, sizing, selection or shared refresh behaviour |
| 02-02 / 3 | bundle, then all | Invalid metadata, missing image, failing render review or suite failure |

No planned test currently exists. A zero-selection, failed assertion, unexpected live access, missing screenshot or uncovered state blocks sign-off. Save sanitised outputs outside Git and distinguish offscreen evidence from native interaction. Do not execute these checks during planning.
