---
phase: "04"
slug: finger-enrolment-and-names
status: validated
nyquist_compliant: true
wave_0_complete: true
---

# Phase 4 validation contract

Complete within the fake-only scope. See the [verification record](04-VERIFICATION.md).

Use the external Phase 4 `isolated.sh` runner, Swift XCTest, fake transport, deterministic clock and synthetic helper sequences only. Keep the test guard and unsigned Mach-O checks. The existing Python regression suite uses mocks and isolated test servers. Never run a live request, even to check cleanup.

| Requirement | Evidence |
|---|---|
| FING-01 | Occupancy, labels, count, holes, old and malformed snapshots, capacity, stage transitions, matching slot plus index, stale OK, fail, timeout, change/disconnect, cancel and late replies. Exactly one command per confirmed intent. |
| FING-02 | No edit before pause acknowledgement. Pause refresh under fake time. Label verification, failed and delayed starts, edits and renewals. One ordered release per owned pause on success, error, cancel, dismissal, navigation, close and termination. No release for a foreign pause. |
| FING-03 | Destructive confirmation with default cancel, one POST only, refreshed occupancy verification, name disappearance alone insufficient, disconnected/failed/timeout no retry. |
| Cross-cutting | Check request history for zero passive mutations, same-origin enforcement, no token logging, no raw request dumps. Full helper + Swift test counts, unsigned build log, render pairs and checksums in scratch. |

Zero selection, unsafe dependencies, unexpected writes, stale evidence, skipped cleanup or a false success block sign-off. Record protocol limits honestly.
