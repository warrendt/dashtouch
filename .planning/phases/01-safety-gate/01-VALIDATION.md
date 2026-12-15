---
phase: "01"
slug: safety-gate
status: draft
nyquist_compliant: false
wave_0_complete: false
created: "2026-12-15"
---

# Phase 1 validation strategy

**Future checks only.** Baseline tests describe current behaviour. They do not demonstrate the proposed gate. No production activation, real GUI interaction, hardware, real credentials or home-directory writes.

## Test infrastructure

Use `helper/pytest.ini`, `helper/tests/conftest.py` and the repo virtual environment. Before any test, bind `SCRATCH` to the external scratch directory in the brief. Verify it is nonempty, absolute, writable and outside the real home and repository. Use a fresh isolated subdirectory for `HOME` and `TMPDIR`, scratch-only test dependencies on `PYTHONPATH` alongside `helper`, `PYTEST_DISABLE_PLUGIN_AUTOLOAD=1`, `-B` and `-p no:cacheprovider`. Keep the existing Keychain subprocess guard. Stop if isolation cannot be established. Record the command, exit status and sanitised output per run under scratch; never dump fixtures or raw tracebacks.

**Preflight before Wave 0:** Require an executable `.venv/bin/python` and successful imports of pytest, serial and cryptography in that environment. Require an available Node runtime for isolated JavaScript behaviour checks. Stop for human resolution if any is absent. Do not install anything as part of a task. Confirm no native evidence reader can run in a test. For the existing default-port fixture, require an isolated loopback environment where a fake helper cannot be mistaken for the real one. Do not touch any running service.

From repository root in that environment:

- **Quick:** `.venv/bin/python -B -m pytest -p no:cacheprovider --tb=no -q helper/tests/test_daemon.py helper/tests/test_safety_gate.py`
- **Full:** `.venv/bin/python -B -m pytest -p no:cacheprovider --tb=no -q helper/tests` after confirming all selected tests use only fakes or isolated loopback fixtures. Block external requests and unmocked platform operations. If isolation cannot be proven, record the missing coverage and stop.
- Run quick after each implementation task, targeted tests for affected contracts and full after each wave. A failing test during initial test design must fail for the intended policy reason. All final checks must pass. No run qualifies as a live-field guarantee.

**Planning-time checks:** [VALIDATED: the existing interpreter, scratch pytest, serial, cryptography and Node are available. Collection only found 214 existing cases, including the four reply-dependent tests and the loop recovery test.] [UNVALIDATABLE: the new safety, status and ring behaviours require future implementation and tests.] See `test-preflight.txt`, `node-version.txt` and `collection-only.txt` in the external evidence directory. Collection is not a suite pass. Zero selected tests, missing scenarios or any unexpected exit block completion.

## Wave 0 and verification map

First add the missing `test_safety_gate.py`, a synthetic evidence provider and clock, and spies for encryption and serial writes. Reuse the fake serial and mocked credential fixtures. No production allow override.

| Check | Requirement | Evidence required | Initial state |
|---|---|---|---|
| Helper boundary | SAFE-02, SAFE-03 | Quick: valid event consumed once, no encryption, no response, no pending release, replay rejected; preserve other commands | Pending |
| Context classification | SAFE-01, SAFE-02 | Quick: secure on/off/unknown × every named candidate and ordinary apps; identity/session mismatch, focus change, stale/absent samples, exceptions, timeouts. Even ideal inputs end in refusal on current HID. Assert reasons, not just the final boolean. | Pending |
| Denial visibility | SAFE-03 | Full: safe reason survives board timeout without claiming delivery. Test status, output, errors and event history with synthetic sentinels. | Pending |
| Regression and limits | SAFE-04 | Full: cache rotation, auth failures, replay, BOOT, reconnect and simulated focus loss after hypothetical handoff. State what the tests cannot prove. | Pending |

## Per-task verification map

| Plan / task | Requirements | Evidence | Threats | Status |
|---|---|---|---|---|
| 01-01 / 1 | SAFE-02, SAFE-03 | Quick and protocol vectors: counter, no output and fixed diagnostics | T-01-02, T-01-03 | Pending |
| 01-01 / 2 | SAFE-01, SAFE-02 | Quick: classified candidate and unknown cases, budget and faults | T-01-01, T-01-04 | Pending |
| 01-01 / 3 | SAFE-03 | Quick, full and actual ring function with synthetic snapshots: refusal text, timeout, recovery and fresh enrolment | T-01-03, T-01-06 | Pending |
| 01-02 / 1 | SAFE-03, SAFE-04 | Quick: loopback snapshots and redacted activity history | T-01-05, T-01-06 | Pending |
| 01-02 / 2 | SAFE-01, SAFE-02, SAFE-04 | Quick: identical observations, divergent later focus, equal refusal | T-01-07 | Pending |
| 01-02 / 3 | SAFE-04 | Full plus explicit decision; missing evidence blocks adoption | All | Pending |

**Review only:** Read the changed behaviour and evidence together. Record whether to accept loss of typing or hold rollout. Neither outcome permits release based on foreground heuristics. No live prompt test.
