---
phase: "03"
slug: password-storage
status: validated
nyquist_compliant: true
wave_0_complete: true
---

# Phase 3 verification contract

Completed with synthetic inputs and mock drivers. See [verification](03-VERIFICATION.md) for evidence and limitations.

Retain the existing Python fixtures, XCTest injection, private scratch runner and unsigned assembly. Keep all test Keychain operations in memory. No live status request this phase: the daemon may refresh credentials during a status read. Do not include an entry, bytes, lengths, OS exception details or raw request bodies in test failures. Store only sanitised test output and synthetic renders under the external evidence directory.

| Surface | Required evidence before completion |
|---|---|
| PASS-01: read-only helper and decoder | Effective serial and custom override, missing and ambiguous identity, old helpers, invalid shapes, stale/error reads. No unrelated credential data. |
| PASS-01/02: writer | Mock call order and exact class/service/account scope; update, create only on miss, duplicate race, denial, cancellation, generic failure. No secret read. |
| PASS-01/02: model and lifecycle | No write before confirmation, identity change during validation, repeat clicks, invalid input, cancellation, tab change, window close, later completions and zero retained entry after each terminal outcome. |
| PASS-02: integration | Complete helper and Swift suites, synthetic appearance pairs, assembly with no signature and grep-style review of binding, writer, sinks and mock-only tests. |

Any missing check, empty test selection, live dependency or leaked value blocks completion. Source checks are evidence of code paths, not a guarantee that the OS clears every copy of Swift-managed memory.
