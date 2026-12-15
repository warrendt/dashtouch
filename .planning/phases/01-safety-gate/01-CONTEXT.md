# Phase 1: Safety Gate

**Decision:** 2026-12-15 13:35 SAST, second brief. The owner chose the softer gate. This supersedes the deny-all plan at `f765cf5`.

<domain>
Execute the helper and firmware safeguards, test with fakes and compile only. Plan the SwiftUI skeleton afterwards. No flashing, deployment, live GUI, hardware or Keychain tests. Keep scratch and evidence outside the repo and real home. Local commits only.
</domain>

<decisions>
- **D-01:** Preserve normal authorised unlock. Require both secure input and an exact trusted foreground process at a verified match. Unknown, error, PAUSE and ordinary apps deny.
- **D-02:** Have the updated board wait for a fresh approval before each small chunk and Return. Abort on missing, invalid or late approval. Never auto-retry a stopped match.
- **D-03:** A verified denial still consumes the counter. Report a local reason without secrets. Preserve enrolment, naming PAUSE, auto-resume and reconnect semantics.
- **D-04:** Wrong-field risk remains. Explain system-wide secure input, terminal ambiguity, old firmware and in-flight keystrokes. Compile with a fake key, never flash. Keep operator steps in the scratch summary.
</decisions>
