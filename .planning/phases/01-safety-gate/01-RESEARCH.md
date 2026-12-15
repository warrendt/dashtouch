# Phase 1: Safety Gate - Research

**Researched:** 2026-12-15 (source read only; nothing executed)
**Scope:** SAFE-01..SAFE-04, the wrong-field refusal gate in the Python helper. No app, firmware rewrite or release.
**Confidence:** HIGH on the enforcement point, MEDIUM on Apple signal limits.

<user_constraints>
## User Constraints (from 01-CONTEXT.md)
- D-01 Enforce at the verified match boundary in the helper; must work with no menu app, at startup and after reconnect. A UI pause is not enforcement.
- D-02 Require affirmative secure event input AND a verified foreground system-auth context in the same active session. loginwindow, SecurityAgent, lock/screen saver and local sudo in a secure terminal are evaluated separately. Deny ordinary fields, uncertain identity, stale data, errors, unsupported sessions and focus changes.
- D-03 Never typing into a wrong field outranks availability. Global secure input plus a process cannot bind HID to a field. No production release on those two signals alone. Document the typing loss and stop for review. No flag or fallback weakening, no prompt inspection, no keyboard capture.
- D-04 Preserve event verification, replay consumption, reconnect semantics, unrelated commands. Denials must be understandable without sensitive disclosure. Synthetic inputs, fake credentials/serial/clock/focus, scratch-only evidence. No live GUI, Keychain, hardware or home writes.
- Deferred: menu/Settings, password-item changes, enrolment, login management, release, PIV note.
</user_constraints>

<phase_requirements>
| ID | Support |
|----|---------|
| SAFE-01 | Gate decision at the match branch, fail closed on any missing/stale/changed evidence |
| SAFE-02 | Deny before `protocol.encrypt_password` and `send_command` |
| SAFE-03 | Counter advance happens before the gate; distinct non-secret denial state |
| SAFE-04 | Fake-only tests, matrix below; documented consequence |
</phase_requirements>

## Summary
The enforcement point on the Mac is the `EV` branch of `Daemon.handle_line` (`daemon.py:147–176`): credential refresh, event verification, counter advance, encryption, serial reply. Withholding the reply needs no change to the reviewed firmware. Without a reply the board times out after about three seconds. On receiving a valid reply it types immediately; there is no recall or destination binding. This finding applies to the checked-in firmware, not arbitrary USB devices. See `firmware/dashtouch/dashtouch.ino:127–175,237–271`.

**Feasibility finding (fail closed):** the helper can reliably *refuse*. It cannot *prove* the destination. Secure event input is a system-wide flag with no supported owner query, and the frontmost app identifies a process, not a field ([Apple TN2150](https://developer.apple.com/library/archive/technotes/tn2150/_index.html); [Apple DTS thread](https://developer.apple.com/forums/thread/848711); [NSWorkspace.frontmostApplication](https://developer.apple.com/documentation/appkit/nsworkspace/frontmostapplication)). Any process can enable secure input and a focus change after the reply can redirect later keystrokes. Per D-03 these two signals are necessary, never sufficient. No code path may treat them as sufficient.

**Primary recommendation:** Implement the gate as a pure, injectable decision function called after counter consumption and before encryption. With the current USB-keyboard transport (no destination binding), the production decision for every input is DENY. Evaluate the detector's necessary conditions as a tested layer, but the final result stays refusal until a bound transport exists. Document that existing typing stops working and halt for human review before adoption.

## Architectural Responsibility Map
| Capability | Primary | Secondary | Rationale |
|---|---|---|---|
| Refusal decision | Helper daemon (Mac) | - | Only place before encryption/serial write |
| Secure-input and foreground evidence | Helper (injected reader) | - | Must work with no app |
| Replay/auth | `protocol.verify_ev` | - | Unchanged |
| Denial reporting | Helper state/log (non-secret) | later UI | Phase 2 renders it |
| Typing | Board firmware | - | No recall; nothing to change here |

## Standard Stack
No new packages. Use the existing Python helper and pytest. [VERIFIED: helper/tests layout via glob] Any system-signal reader is an injected callable, so tests need no native bindings, GUI or privilege. Selecting a real reader implementation is an implementation-time choice that must not add a dependency without a legitimacy check (Package Legitimacy Audit: none required for this research; no packages recommended).

## Architecture Patterns
```
board EV line -> handle_line -> refresh creds -> verify_ev (reject => no reply, existing)
   -> _last_counter = counter  (consumed even if denied)
   -> gate(evidence_snapshot, session, clock) -> DENY (always, on unbound transport)
        -> record non-secret denial, NO encrypt, NO send_command, NO last_match
```
- **Pattern:** a single `decide(snapshot) -> Decision(allow, reason_code)` with reason codes (e.g. secure-input-off, not-auth-surface, stale, error, unsupported-session, focus-changed, unbound-transport). A final unconditional layer denies while the transport has no binding, with no setting to relax it.
- **Order matters:** gate sits after `self._last_counter = ev.counter` so a denied valid event cannot be replayed later (SAFE-03).
- **Evidence:** snapshot taken once per match, with a monotonic timestamp and the console session identity; re-checked immediately before send is meaningless for binding, so do not rely on it.
- Surface auth contexts separately: loginwindow, SecurityAgent, screensaver/lock, local sudo in a secure terminal. The terminal case is a normal shell or remote session in front of the same process; treat as denied without verified local sudo and binding. [CITED: SUMMARY.md]

### Anti-Patterns
- Allowing when both signals look good (violates D-03).
- Retry or queue the reply until focus is "right".
- Environment/flag/config override or "permissive on error" fallback.
- Setting `last_match` or logging "sent" on denial (SAFE-03).
- Using `PAUSE` as enforcement: it only suppresses future scans, expires after 90 s, clears on reconnect. [CITED: SUMMARY.md, link.cpp:213-219, daemon.py:75-87]
- Inspecting prompt content or capturing keystrokes.

## Don't Hand-Roll
| Problem | Use | Why |
|---|---|---|
| Auth/replay | existing `protocol.verify_ev` | Already vectorised |
| Redaction | existing `send_command` PW redaction (`test_send_command_redacts_pw_payload`) | Keep secrets out of logs |

## Common Pitfalls
1. **Gate before counter update** leaves a replayable valid event. Place it after.
2. **Denial path still encrypts** (secret materialises in memory/log). Deny before `encrypt_password`.
3. **Denial sets `last_match`/prints "sent encrypted password"** misreports delivery; existing tests (`test_valid_ev_records_last_match`) assume success semantics.
4. **Exceptions in a reader default to allow.** Every exception, timeout and None must deny.
5. **Stale snapshot** reused across events; require a fresh read per match with a bounded age.
6. **Proof conflation:** withholding the reply is proven; where later keystrokes land is not. Do not claim the latter.
7. **Log leakage:** reason codes only; no app titles, field text, raw EV or credentials.
8. **Reconnect/startup:** gate state must be constructed denied; BOOT resets `_last_counter` and must not reset or loosen the gate.

## Assumptions Log
| # | Claim | Section | Risk |
|---|---|---|---|
| A1 | Attached hardware matches the reviewed firmware | Summary | Source confirms the timeout; no device test or version check |
| A2 | A system-wide secure-input state can be read by an in-process helper reader without a supported owner query | Feasibility | The reader mechanism choice may be restricted by launchd/session context; verify at implementation with fakes only |
| A3 | The helper can establish that the intended foreground surface belongs to its active session | Architecture | [CGSessionCopyCurrentDictionary](https://developer.apple.com/documentation/coregraphics/cgsessioncopycurrentdictionary()) describes the caller's session only and can be absent. It cannot prove the foreground prompt. Unknown means refusal. |

## Open Questions
1. **Owner decision (blocking rollout):** accept that all HID typing is refused until a bound transport (e.g. the separate smart-card path) exists, or keep the feature off. Recommendation: ship refusal, stop for review (D-03).
2. Whether a non-secret denial indicator belongs in `daemon.state` (consumed by `/api/status`) versus log-only. Recommendation: a reason-code field, defined in planning so Phase 2 can read it.

## Environment Availability
The existing tests use pytest and fakes. The local virtual environment lacked pytest; baseline tests used a scratch-only installation. Node is available for a headless check of the existing web ring function. Keep test dependencies and caches outside the repository and real home.

## Validation Architecture
### Test Framework
| Property | Value |
|---|---|
| Framework | pytest, existing `helper/tests/` with `conftest.py` redirecting files and blocking the real Keychain [CITED: SUMMARY.md] |
| Quick run | pytest on the daemon module tests (planner to set exact command; not run here) |
| Full suite | the helper test directory |

### Requirements → Tests
| Req | Behaviour | Type | File |
|---|---|---|---|
| SAFE-01 | Decision matrix: each necessary condition missing/stale/errored/changed/unsupported session/ordinary app => deny; four auth contexts evaluated separately; every combination of "good" => still denied on unbound transport | unit | new `test_safety_gate.py` ❌ Wave 0 |
| SAFE-02 | Denied EV: `FakeSerial.written == []`, `encrypt_password` not called (spy) | unit | `test_daemon.py` new cases |
| SAFE-03 | Denied valid EV advances `_last_counter`; same line replayed => still no reply; no `last_match`; distinct non-secret reason; BOOT/reconnect keeps gate denied | unit | `test_daemon.py` |
| SAFE-04 | Fake clock/focus: focus changes mid-evaluation, snapshot ageing, reader exceptions, transport silence; captured stdout/stderr/log contain no fake password or raw EV | unit | new + existing fixtures |

### Existing tests affected (names, `helper/tests/test_daemon.py`)
Four expectations assume the first valid event sends a reply. Change their assertions, not the production policy:
- `test_valid_ev_gets_pw_reply` (76): consume counter, zero writes.
- `test_replayed_ev_gets_no_reply` (85): currently expects one write across two events. Expect zero and prove only the first reached policy.
- `test_valid_ev_records_last_match` (282): no success state on refusal.
- `test_daemon_picks_up_rotated_password_after_ttl` (362): verify cache rotation independently of serial output using mocked calls; retain protocol vector tests.

Preserve within-TTL read counts, missing credentials, tamper/replay classification, BOOT, reconnect, redaction and unrelated commands. Watch `daemon.py:149,161,446–453` and `protocol.py:32`: raw event and exception paths currently exist. Sanitise at the source, including exceptional exits. Do not introduce a test-only allow switch.

### Sampling
Per task: the daemon and new gate test files. Per wave and phase gate: the whole helper suite green, evidence saved under the scratch folder. Executors run them, not this research.

### Wave 0 Gaps
- `test_safety_gate.py` (matrix), fake evidence provider, fake clock/session fixtures, spy for `encrypt_password`.

## Security Domain
| ASVS | Applies | Control |
|---|---|---|
| V2/V3 | partly | session binding: gate evidence must belong to the active console session |
| V5 Input validation | yes | untrusted board line already validated by `verify_ev` |
| V7 Logging | yes | non-secret reason codes only |
| V8/V9 | yes | no encryption or output on denial; existing credential cache may be populated |

Threats: other app enabling secure input (spoofing) → no sufficiency; focus change after reply (tampering) → unbound transport denied; stale evidence → freshness bound; replay of denied event → counter consumed; log leakage → redaction tests.

## Limitations (record in the plan and docs)
- Current typing via the board's keyboard will stop working for all contexts once enforced; this is intended by D-03.
- Re-enabling needs a transport with destination binding, out of scope.
- Withholding proof ≠ keystroke landing proof.
- Real signal-reader behaviour in loginwindow/lock contexts is unverified (no live GUI allowed); only fakes are tested.

## Sources
- HIGH: `daemon.py:120-189`, `01-CONTEXT.md`, brief line 21, REQUIREMENTS.md SAFE-01..04 (read this session).
- MEDIUM: SUMMARY.md citing Apple TN2150, Apple DTS 848711, NSWorkspace docs (not independently re-fetched).
