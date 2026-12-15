---
phase: "01"
slug: safety-gate
status: validated
nyquist_compliant: true
wave_0_complete: true
created: "2026-12-15"
---

# Soft gate validation

Completed under the authorised fake-only and compile-only boundary. See [verification](01-VERIFICATION.md) for final results and evidence locations.

Use only the external scratch root in the brief. Redirect HOME, TMPDIR, caches and output there. Use `.venv/bin/python -B -m pytest -p no:cacheprovider --tb=no` with `helper` and scratch test dependencies on PYTHONPATH. Preserve the Keychain guard. Block live focus probes; use synthetic inputs and mocked devices only. No real foreground queries or GUI drives. Zero collection and unexpected skips are failures.

| Plan | Coverage | Required evidence |
|---|---|---|
| 01-01 | SAFE-01, SAFE-03 | Fresh secure input × recognised and unrecognised process, error, paused, replay, disconnect, refusal text, no secret output |
| 01-01 + 01-02 | SAFE-02 | Same challenge protocol on each side, changed process or secure input, denied first chunk, interruption, stale/invalid continuation, timeout, Return, pause |
| 01-02 | SAFE-04 | Host-side tests with fake I/O, scratch ESP32-S3 build with dummy header only; no upload |
| Integration | SAFE-04 | Full isolated helper suite, risk note and manual handoff. Distinguish source review and simulated outcomes from live behaviour. |
