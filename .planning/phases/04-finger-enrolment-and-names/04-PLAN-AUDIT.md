# Phase 4 plan audit · 2026-12-15

Independent review of `ff77272` against brief 5 and the existing helper contract passed with no blockers. Amendments made before execution:

1. Limit each helper request to 2 seconds. Give orderly quit an 8-second bound including draining a pending operation, attempting release on the original session and checking its result. Force-quit, a dead helper or a changed board cannot guarantee acknowledgement; the board's 90-second expiry remains the fallback.
2. Require an exact new terminal result and a later valid index read. No stale, malformed, missing or regressing index proves deletion. The same sequence number after the matching result is normal for `INDEX_OK`.
3. Require a named fake test `testPassivePathsNeverMutate` for launch, open, refresh, polling and error recovery, plus per-exit request histories. Keep only sanitised test evidence outside Git.

No new protocol is necessary. The existing helper deletes the name before device confirmation and cannot cancel a dispatched enrolment. A pause has no server-side ownership identifier; reject an existing pause and do not overlap editors. Never replay an operation on timeout or token rejection.
