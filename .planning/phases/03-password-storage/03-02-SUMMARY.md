---
phase: 03-password-storage
plan: "02"
status: complete
subsystem: macos
requires: [03-01]
provides: [Password Settings pane, Confirmation lifecycle, Mock-only verification]
affects: [04-finger-enrolment-and-names]
requirements-completed: [PASS-01, PASS-02]
---

# Password pane and lifecycle

`a012d31` adds the main-actor editor and confirmation model. `fc70ed2` connects it to the native toolbar, adds the grouped Password Form, and covers retained-window closure, stale callbacks, pane changes and delayed operations. Only the app composition root supplies the live writer. Settings activation requests a current account. A separate bodyless status read revalidates the confirmed destination before dispatch. Shared readings may revoke but never grant authority.

The model clears the editor immediately on confirmation. It releases pending data on cancellation and clears its owned byte buffer after dispatch. A late write cannot repopulate a reopened pane. An already-started system call cannot be undone. A failed follow-up refresh blocks further writes but retains the completed receipt. Only a busy flag feeds the menu. There is no prefill, read-back, reveal or password HTTP route.

`ad29c5a` added the static guard and render gate. The final unsigned build includes 52 offscreen PNGs: the original 34, seven password states in two appearances, and two extra pairs for the maximum supported board serial and confirmation. See `phase3/swift-tests.txt`, `phase3/helper-tests.txt`, `phase3/build.log` and `phase3/audit/` outside Git. Live Keychain permissions and real login behaviour remain untested.
