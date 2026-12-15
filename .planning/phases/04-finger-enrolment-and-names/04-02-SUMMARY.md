---
phase: 04-finger-enrolment-and-names
plan: "02"
status: complete
subsystem: macos
requires: [04-01]
provides: [Fingers settings, Guided sheets, Deferred termination, Enrolled count]
requirements-completed: [FING-01, FING-02, FING-03]
---

# Native Fingers settings

The sixth toolbar pane exposes a numbered, scrollable list, capacity, free-slot enrolment, separate name and rename actions, and destructive confirmation. The card reads the enrolled count from validated occupancy. It never shows finger names. A single operation drives native sheets and the read-only progress indicator. A password write and finger changes cannot be started together from Settings.

`64639cb` and `063a24b` test and implement the bounded quit coordinator. `7e59c65` wires navigation, close, app focus loss, cleanup and operation results into the SwiftUI and AppKit shell. Tests use hidden windows, injected transports and clocks. The helper, firmware, launch job and Keychain were not changed.

74 Swift tests and 272 Python tests passed. The unsigned build produced 78 verified PNGs, including 26 new Fingers captures. See [verification](04-VERIFICATION.md) and `phase4/evidence-check.txt` in external scratch. The helper's lack of remote cancellation, early label deletion and unacknowledged cleanup on a lost connection remain documented limits.
