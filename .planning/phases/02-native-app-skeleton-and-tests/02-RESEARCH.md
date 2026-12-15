# Phase 2: Native App Skeleton and Tests - Research

**Researched:** 2026-12-15 · **Confidence:** MEDIUM (local sources only; Context7 quota exhausted)
Requirements: MENU-01, STAT-01, STAT-02, PREF-01, TEST-01. Read-only: no password, enrolment, helper writes or login management.

<user_constraints>
## User Constraints
- Locked: read-only SwiftUI skeleton, native AppKit `NSStatusItem`/`NSMenu`, toolbar `NSTabViewController` Settings, isolated unit tests only. Local commits only. Never read or log the Mac password; no live Keychain, hardware or GUI automation.
- Spec authority: docs/design/MACOS-UI-SPEC.md (MB-1–3, M-1–6, S-1–5, K-1–4, §8). [VERIFIED: read this session]
</user_constraints>

## Summary
Build an accessory app (macOS 15+) with one retained status item, a menu built from a `[MenuEntry]` model in `menuNeedsUpdate(_:)`, and one hosted SwiftUI status card. Status comes from `GET /api/status` on the published loopback link through an injected client. Settings is one retained toolbar window hosting SwiftUI grouped Forms. Apple SDK symbols checked present: `menuNeedsUpdate(_:)`, `NSHostingView`, the `willPerformHTTPRedirection` delegate (refuse redirects), `frontmostApplication` (app only, not prompt). [VERIFIED: evidence/apple-sdk-checks.txt]

**Primary recommendation:** Protocol-driven core (`StatusClient`, `LinkReader`, `Clock`, `PrefsStore`) with fakes; UI stays thin.

## Standard Stack
Proposed: Swift 6 + SwiftUI + AppKit, SwiftPM package with a library target (logic), thin app target and XCTest. No third-party packages. Verify the complete build environment only in an authorised implementation session.

## Status contract (decode only these)
`GET /api/status`, no token. [VERIFIED: .planning/research/SUMMARY.md]
- `connected` bool, `port_problem` string?, `sensor` string, `paused` bool, `fp_swap_reboot_required` bool, `health[]` (only `id,ok bool|null,state`). Ignore slot names, history, raw details and all unrelated keys.
- `gate` bool, initially false, firmware capability only (not permission to type; false when old or unknown or absent from an older helper). `match_denial` null or exactly `secure_input_off`, `unsupported_focus`, `unavailable`, `paused`, `stopped`. Ignore `last_match` (nullable slot and score); it never proves typing.
- Unknown `match_denial` strings decode as "unrecognised" (not failure). Missing field = nil. Denial copy is fixed local text per enum; never echo helper strings. `paused` is the board flag, shown separately from `match_denial=paused`.
- UI rule: card never says "typing allowed". Follow 02-UI-SPEC.md for capability, denial and pause copy.

## Architecture
- Link: read `webui-url` through injected `LinkReader` (fresh per attempt); accept only `http://127.0.0.1:<1–65535>/` with no userinfo/query/fragment/extra path; default 3274; otherwise unavailable. Session delegate declines redirects; request timeout ≈2 s; non-200, bad JSON or missing required field = failure.
- `StatusStore` (`@MainActor @Observable`): states checking / fresh / unavailable / stale; coalesce fetches, generation counter drops superseded responses, success time only on success, poll timer only while menu open.
- Menu order per NATIVE-SKELETON: card, separator, Refresh ⌘R, Settings… ⌘,, About Dashtouch, separator, Quit ⌘Q. Quit never touches helper.
- Settings: one `NSTabViewController(.toolbar)`, panes General, Integrations (helper detection + Re-check), Advanced (sanitised diagnostics), About; width 540, height 320–640; selection via injectable prefs; `NSApp.activate()` before showing; About selects pane in same window.

## Don't Hand-Roll
URL validation via `URLComponents` strict checks; no custom HTTP; no JSON scraping; no Keychain code in this phase.

## Pitfalls
- Treating `connected` or cached `sensor: ok` as current (show unchecked when disconnected).
- `ok: null` shown as success; stale response overwriting newer one; timer running with menu closed.
- Following redirects or accepting `localhost`/non-literal hosts; logging response bodies.
- Rebuilding native items while the hosted card is live (update the card's model only).
- Inferring safety from absent denial or `last_match`.

## Environment Availability
`xcrun` located Swift and reported SDK 27.3. The deployment target is macOS 15; compilation is deferred. `helper/dashtouch_helper/webui.py:20,441,491` confirms the published file is `~/.dashtouch/webui-url`. Use a fake reader during tests. Only file absence permits the default; malformed, unreadable or rejected input must not initiate a request.

## Validation Architecture
| Property | Value |
|----------|-------|
| Framework | XCTest, SwiftPM `swift test` (no GUI session) |
| Quick / full | `swift test --filter DashtouchCoreTests` / `swift test` |
| Evidence | Light/dark renders from an isolated offscreen harness saved outside Git |

| Req | Behaviour | Tests (fakes only) |
|-----|-----------|--------------------|
| STAT-01 | Link validation, redirect decline, decode fixtures incl. `gate`, `match_denial` enum + unknown, `paused`, `last_match`, old helper without gate = false | LinkParser, StatusDecoder, FakeTransport |
| STAT-02 | first failure→unavailable; fresh→stale→fresh, racing completions, timestamp, timer lifetime | StatusStore + fake clock |
| MENU-01 | Entry order, shortcuts, actions, icon shape per state, Quit isolation | MenuModel |
| PREF-01 | One window, refocus, pane restore, About routing, title | SettingsController + in-memory prefs |
| TEST-01 | No network/Keychain/prefs/home access | Injected deps; grep-guard in tests |

Wave 0: package scaffold, fixtures, fakes. Gate: full `swift test` green.

## Security Domain
ASVS V5 input validation (link, JSON), V9 communications (loopback, no redirects), V7 logging (no raw bodies, secrets or tokens). No V2/V3/V6 in scope. Threats: untrusted link file (strict origin check), data leak via diagnostics (sanitised enums only), misleading safety UI (policy copy above).
