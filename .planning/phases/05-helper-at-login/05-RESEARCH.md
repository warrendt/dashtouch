# Phase 5: Helper at Login - Research

**Researched:** 2026-12-16 · **Base:** `d785cdc` on `yd-esp32-s3` (verified in brief) · **Confidence:** MEDIUM-HIGH
Sources: repo reads only (`helper/dashtouch_helper/cli.py`, `daemon.py`), `brief-phase5.md`, `phase4/phase5-contract.txt`, `phase4-summary.md`, `docs/design/MACOS-UI-SPEC.md`. Context7 quota hit; no live commands, no SDK queries beyond the saved extracts.

<user_constraints>
## User Constraints (from brief)
- Locked: fakes only, temp-HOME plist fixtures, no real service operations, no hardware, no GUI launch, no writes in the real home, no push/merge, no signing or Keychain writes.
- Two separate states: registered/running now vs configured for next login. Read-only status never mutates.
- Keep an existing `DASHTOUCH_SERIAL_PORT` pin. Preview, confirm, verify both states, show partial failure.
- Menu-bar app launch at login (`SMAppService.mainApp`) only behind a protocol/fake, **off by default**; real registration waits for signed phase 6.
- Deferred: signing, notarisation, real-hardware checks (Warren does these himself).
</user_constraints>

## Summary
Reuse the existing CLI path. In `cli.py`, `PLIST_PATH` is `~/Library/LaunchAgents/com.dashtouch.helper.plist`, `agent_is_loaded()` runs `launchctl print gui/<uid>/com.dashtouch.helper`, `cmd_install_agent` writes the plist, then bootout, bootstrap and print, and `cmd_uninstall_agent` only does bootout then print [VERIFIED: cli.py:37,110-114,595-654]. These helpers call `subprocess` and `Path.home()` directly, so a thin injectable wrapper is needed for tests.

**Primary recommendation:** add a Swift `AutostartService` protocol (registration, plist file state, install/remove with a pin) with a fake, and a small Python seam (home and launchctl runner injectable) fixing uninstall and pin retention. Do not call launchctl from tests.

## Findings
- **Plist state vs registration vs running:** the health row is file existence only (`daemon.py:462-472`). A successful read-only job inspection indicates registration. Only the job's own top-level state can establish that this registered job is running. An HTTP response may come from a manually started helper.
- **Uninstall gap:** `cmd_uninstall_agent` never unlinks `PLIST_PATH`, yet prints "won't start on your next login" [VERIFIED: cli.py:636-654]. Fix: after verified absence, remove only the unchanged, owned plist. Block foreign files, symlinks, unexpected verification failures and unsafe substitutions. If the job remains registered, retain the plist and report partial failure.
- **Pin loss:** `cmd_install_agent` renders from `args.port` only; a reinstall without `--port` drops an existing pin [VERIFIED: cli.py:93-100,599-600]. Parse the existing plist for `EnvironmentVariables.DASHTOUCH_SERIAL_PORT` before overwriting; explicit new port wins. Retain the pin separately while disabled. Preview shows that a pin will be preserved without disclosing a local path.
- **Partial failures to model:** plist written but bootstrap failed (cli.py:611-618 returns 1 with plist left); bootstrap ok but print fails (620-625); bootout failed on uninstall. Re-read both states after every action; never infer from the exit code.
- **Install's first bootout stops the running helper;** the confirmation must say that a running helper restarts briefly. Tests never execute it.
- **Passive paths:** launch, open Settings and refresh may only read the plist file and `GET /api/status`. Explicit launch-service inspection (`launchctl print`) only after the user presses **Check Status**. No launch-service or CLI call from `init`/`onAppear`/timers; assert with a recording fake.
- **App launch at login:** spec lists "Launch at login" under General (`MACOS-UI-SPEC.md:236,248`). Decision: protocol `MainAppLoginItem` with `status`/`register`/`unregister`, default off, only the fake in phase 5; real `SMAppService.mainApp` wiring deferred to phase 6 as it needs a signed bundle [CITED: brief; ASSUMED re. API behaviour on unsigned builds].
- **UI:** General tab Startup section: two status rows, "Start helper at login" toggle driving preview-confirm sheet, result with per-step outcomes; short autostart line in menu status card.

## Architecture
Settings view → `AutostartModel` (state machine: idle · previewing · confirming · applying · verified · partial) → `AutostartService` protocol → {real: wraps CLI/launchctl, constructed only in an explicitly-invoked action; fake: in-memory plist + registration + running flags with failure injection}. Python: `render_plist`/install/uninstall take `home`, `runner` parameters.

## Don't Hand-Roll
`plistlib` for reading pins (never regex the XML); `html.escape` already used for the port; existing `render_plist` and template.

## Pitfalls
1. Calling the real `PLIST_PATH` in tests (resolved at import from `Path.home()`) — patch it to a temp dir. 2. Treating plist exists as running. 3. Passive refresh invoking `launchctl print`. 4. Uninstall deleting the plist when unload failed. 5. Pin dropped on reinstall. 6. Evidence leaking personal paths (use fixture paths).

## Assumptions Log
| # | Claim | Risk |
|---|-------|------|
| A1 | Job inspection text can vary by OS release | Keep an unrecognised state distinct from running and a failed inspection distinct from not registered |
| A2 | Separate menu app opt-in is desirable | [Apple mainApp](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp) is the candidate for the signed phase. Registration is deferred by the brief. |

## Validation Architecture
| Property | Value |
|----------|-------|
| Framework | XCTest (macos/, baseline 74) · pytest (helper/tests, baseline 272) |
| Quick | Run the guarded Swift runner with an Autostart filter and pytest's agent selection through the isolated environment. Use at most two Swift jobs and one build at a time. |
| Full | whole suites, no regression from 74/272 |

| Behaviour | Test | Type |
|-----------|------|------|
| Status never mutates; passive paths make zero launch-service calls and no plist writes | recording fake asserts | unit |
| Check Status is the only trigger of registration inspection | model test | unit |
| Loaded-not-at-login, at-login-not-loaded, on, off render distinctly | state matrix + offscreen renders (light/dark) | unit/render |
| Install keeps existing pin; explicit port overrides | temp-HOME plist fixtures | pytest |
| Uninstall removes plist only after unload; keeps it on unload failure | fake runner | pytest |
| Partial failures (plist ok/bootstrap fail, print fail) surfaced | failure injection | unit |
| Main-app login item default off; fake only | unit | XCTest |
| Real `~/Library/LaunchAgents` untouched | before/after listing and checksum (read-only) | evidence |

Wave 0: fake runner/home seam in Python, Swift protocols and fakes. Sampling: quick after each task, full at phase gate.

## Security
Plist and pin are untrusted input (escape on write, parse with plistlib); no secrets, no Keychain. ASVS V5 applies to port/plist parsing; V4 n/a.
