---
phase: 04-finger-enrolment-and-names
status: passed
verified: 2026-12-15
score: 3/3
---

# Phase 4 verification · fakes only

**Scope:** native implementation at `7e59c65`, [plan audit](04-PLAN-AUDIT.md), existing helper contract. No live request, board operation, LaunchAgent action or Keychain access was used to verify Phase 4.

| Requirement | Evidence |
|---|---|
| FING-01 | Scripted HTTP and fake-clock tests cover count, holes, unknown index/capacity, orphan labels, full board, all three prompts, queue acceptance, stale and mismatched events, delayed indexes, timeout, disconnect, cancellation and no replay. The named passive-path test observes zero authorisations and mutations. |
| FING-02 | The editor waits for acknowledgement. The fake records pause, renewal, one label command and one release in order. Additional tests cover missed acknowledgement, failed transport, loss, pre-existing foreign pause, replacement board, cancellation, dismissal, switching tabs, app focus loss, window close and quit. Suspended acquire, renew, save and resume operations exercise cleanup ordering and an eight-second quit bound. |
| FING-03 | Deletion requires a separate destructive action; Cancel is the default. A new matching deletion result plus a later valid absence is required. Losing a label, a stale result or a missing index does not count. |

The external `phase4/` directory contains `swift-tests.txt` (74 passed), `helper-tests.txt` (272 passed), `build.log`, `audit/action-tests.txt`, `audit/action-sites.txt`, `evidence-check.txt` and `renders/SHA256SUMS`. The unsigned arm64 build has a macOS 15 minimum. All 78 PNGs passed verification, including 13 new appearance pairs. They show real view content driven by synthetic inputs, not live menu interaction.

Confirmed operation order is not a guarantee of device state. A lost reply can obscure a completed request. Cancellation cannot recall an enrolment, a failed delete may lose the label, and a terminated process cannot guarantee immediate release. Resume is attempted on the pinned original session, never redirected to a known replacement. The firmware expiry is the fallback. See the [operator notes](../../../macos/README.md#fingers).
