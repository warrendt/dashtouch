---
phase: 03-password-storage
plan: "01"
status: complete
subsystem: identity-and-storage
provides: [BoardAccount, StatusClient.resolve, KeychainWriting]
affects: [03-02]
---

# Effective identity and scoped writer

`713dc7f` extends the existing status GET with the running daemon's effective `board_serial`, including custom overrides. It adds no password route. The app accepts exact 1–64 byte printable ASCII serials with no edge spaces. Missing, malformed or duplicate identity fields, a disconnected board or port ambiguity block the destination. `StatusClient.resolve(expected:)` always fetches anew. Loopback is not authenticated, and a later device change is still possible.

`9edb8c5`, `02d25c6` and `b6d8dd3` add the fake-driver tests, serialised Security writer and read-only integration. Only a scoped update miss permits one add in the same default file-based keychain. There is no read-back, delete or ACL change. The helper strips edge whitespace and the firmware needs 1–127 printable ASCII bytes, so incompatible entries are rejected unchanged.

After the [plan audit](03-PLAN-AUDIT.md), the status and writer tests passed with 9 and 7 cases respectively. The 272-case helper suite passed, including the exact override and five-second cache boundary. See external `phase3/logs/StatusTests.txt`, `phase3/logs/KeychainWriterTests.txt` and `phase3/helper-tests.txt`. No live item or service was used. `SecKeychainCopyDefault` has an SDK deprecation warning; the reference scopes legacy compatibility. Neither cross-process permissions nor actual login were verified.
