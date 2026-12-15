# Phase 1: soft-gate feasibility

See [baseline review](../../research/SUMMARY.md). The helper has a single verified match branch before encryption. The firmware's blocking `handleMatch` previously typed the whole response before polling serial again. Slowing output alone lengthens exposure. A new per-chunk wait lets the helper stop subsequent typing even if a STOP message is lost. It must also service PAUSE during the wait.

## Decision and limits

Use the SDK's secure-input boolean and foreground process identity, not a window title or field text. The legacy foreground APIs are deprecated; a failed lookup is a denial, never an implicit allow. Exact OS executable paths narrow the list. Secure input plus Apple Terminal is a proxy for sudo, not proof of local sudo. The same PID may own multiple windows, tabs and fields. The user's login session must already be running for the helper to participate.

Keep the previous authenticated match and encrypted reply. Bind each short-lived continuation to the current event and a fresh board challenge. A new board paired with an old helper must time out instead of silently using the previous all-at-once path. Old boards cannot stop mid-reply. Keep checkpoint counts and tokens out of diagnostics.

## Validation Architecture

Use mocked platform functions, synthetic serial frames, fake clock and credentials, and a host-side firmware check. Test both refusal and successful policy branches and verify compatibility at the wire boundary. Compile the YD-ESP32-S3 target in external scratch with a dummy header. No claim of tested hardware or macOS lock-screen behaviour.
