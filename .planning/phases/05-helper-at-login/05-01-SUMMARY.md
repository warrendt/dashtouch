---
phase: 05-helper-at-login
plan: "01"
status: complete
subsystem: helper
provides: [Explicit agent inspection, Guarded changes, Simulated login fixtures]
affects: [05-02]
---

# Helper state and persistence

`01c5ae2` and `e884baf` cover explicit `agent-status` and the two existing agent commands. Status reports `runtime` (running/loaded/unloaded/unknown), `next_login` (on/off/unknown), `pinned` and an opaque `revision`. The CLI accepts `--expect-revision` to reject stale plans. It never returns the pin or raw launch output in the status response.

Installation keeps the configured pin unless explicitly overridden. Removal requires a matching, owned, unchanged job definition and verified service absence. A private `agent-port` record outside LaunchAgents retains only the pin for re-enabling. Unsafe files and failed verification stop the operation. An interrupted operation can leave partial state, so the native client must recheck both facts.

All 346 helper cases passed, including 74 new fake-service and isolated-file tests. A scratch-only dispatch guard and pytest fixtures isolate credentials, service commands and the test home. `phase5/helper-tests.txt` and `phase5/audit/helper-checks.txt` contain external evidence. This does not establish behaviour on an actual login or validate the real plist.
