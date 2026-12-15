# Phase 1: Safety Gate — Context

**Gathered:** 2026-12-15 from the revised brief · **Status:** ready for planning only

<domain>
The explicit top-priority amendment overrides the older closing parenthesis. Phase 1 protects the password path in the existing Python helper. The macOS app skeleton follows in Phase 2. No implementation or system changes in this planning session.
</domain>

<decisions>
- **D-01** Enforce at the verified match boundary in the helper. Refusal must work without a menu app, on startup and after reconnect. A UI pause is not enforcement.
- **D-02** Require affirmative secure event input and verified foreground system authentication context in the same active session. Evaluate loginwindow, SecurityAgent, lock/screen saver and local sudo in a secure terminal separately. Deny ordinary fields, uncertain identity, stale data, errors, unsupported sessions and focus changes.
- **D-03** Never type into a wrong field takes priority over availability. Global secure input and a process cannot bind HID to a field. No production release on those two signals alone. Document the loss of existing typing and stop for review before adoption. No weakening via flags or fallback, no prompt inspection or keyboard capture.
- **D-04** Preserve event verification, replay consumption, reconnect semantics and unrelated commands. Make denials understandable without disclosing sensitive information. Synthetic inputs, fake credentials, fake serial, fake clock/focus, scratch-only evidence. No live GUI, Keychain, hardware or user-home writes.
</decisions>

<specifics>
Use `.planning/research/SUMMARY.md` and `SAFE-01` through `SAFE-04`. A proof that a reply was withheld is distinct from proof of where later keystrokes land. Test both the detector's necessary conditions and the final refusal on an unbound transport. No app code, firmware rewrite, smart-card prototype, signing or rollout here.
</specifics>

<deferred>
Menu and Settings, password-item changes, enrolment, login management and release. The separate PIV research note is not an implementation commitment.
</deferred>
