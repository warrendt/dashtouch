# Phase 3 pre-implementation audit

**2026-12-15 · pass after amendments.** Independent GSD plan review of `350a0ec` identified no blockers. Both plans address PASS-01 and PASS-02 in dependency order. The following decisions are part of the implementation contract:

| Finding | Resolution |
|---|---|
| Free-text serial overrides may include separators | Permit 1–64 printable ASCII bytes with no edge spaces. Preserve case and punctuation verbatim. Block unsupported identities explicitly. Confirm the complete account. |
| A synthetic decoder alone cannot prove the helper uses the override | Test the actual status handler with a mixed-case, punctuated daemon override. Check exact equality and absence of extra fields. |
| Revalidation is not atomic with a system write | A new, independent status read must match the pinned destination. Record residual replacement risk between that read and the write, and the absence of authenticated peer identity. |
| False green from a missing filter | Explicitly allow the writer and model classes, require nonzero collection and passing counts. |
| Offscreen fixtures could accidentally reach live dependencies | Guard every test source before running, including Settings and offscreen files. Only the production composition root may select the live writer. Never request item data. |

The writer must use only the file-based default Keychain reference for both operations. A failed default lookup, denial, cancellation, duplicate race or other error is terminal. Only an update miss may create. Test exact scope via inert handles; do not inspect live items. No per-entry diagnostics, even on failure. The review distinguishes clearing UI state from guaranteed memory erasure.
