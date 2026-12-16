---
phase: "05"
slug: helper-at-login
status: validated
nyquist_compliant: true
wave_0_complete: true
---

# Phase 5 verification boundary

Completed with fake services and isolated homes. See [the results](05-VERIFICATION.md).

Use only scratch HOME, temp, caches, test logs, fixture plists and unsigned bundle. No launch services, simulator, real helper, Keychain or signed-in UI. Before/after evidence is a non-recursive read-only listing and digest of the target file. Compare local base and remote ref snapshots and record the branch and worktree.

| Requirement | Evidence |
|---|---|
| AUTO-01 | Swift fake service: launch, open, refresh, poll and cancel do not mutate. Separate runtime vs next-login matrix, explicit check, drift, preview, cancellation, single-flight mutation, partial failure and read-back. |
| AUTO-02 | Python fake commands in isolated homes: running/loaded/unloaded, simulated login, enable, disable, pin retention, repeat operations, unsafe files, failed unload or bootstrap, verification and removal failures. No native call allowed. |
| AUTO-03 | Off by default, no bundled registration API, separate simulated login policy with fake success and failure. |
| UI and build | Existing cases still pass; fresh appearance pairs, SHA-256 checks and unsigned arm64 assembly. Fail on empty selections, any live path, missing evidence or mismatched snapshots. |
