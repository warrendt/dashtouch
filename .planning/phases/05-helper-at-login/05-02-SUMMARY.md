---
phase: 05-helper-at-login
plan: "02"
status: complete
subsystem: macos
requires: [05-01]
provides: [General Startup, Confirmation and reconciliation, Menu login reading]
affects: [06-distribution]
requirements-completed: [AUTO-01, AUTO-02, AUTO-03]
---

# General Settings and local startup bridge

`017d7a0` and `b38c823` define and test the fixed startup invocation contract. Only the application root selects the live bridge. Construction is inert. The unsigned local bundle stores a checkout-specific launcher locator and digest outside the repository. The bridge accepts only inspection or a revision-guarded install or removal. Responses are bounded and raw service output never becomes UI text.

`df9459c` adds the shared model, two independent readings, confirmation, post-change inspection, repair, the fifth menu row and seven pairs of offscreen captures. The app's own login policy is separate, off and unavailable without an injected implementation. The real adapter is deferred to Phase 6.

The passive-path test observed no service calls or writes on launch, Settings open, menu polling or refresh. Fake inspection and cancellation preserve state. The 89 Swift cases, 346 helper cases, unsigned arm64 build and 92 PNG checks passed. See [verification](05-VERIFICATION.md). No live launch job was inspected or changed by the app or tests.
