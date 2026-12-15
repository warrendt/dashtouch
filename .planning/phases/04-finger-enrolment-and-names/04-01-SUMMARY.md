---
phase: 04-finger-enrolment-and-names
plan: "01"
status: complete
subsystem: finger-operations
provides: [FingerInventory, FingerSession, FingersModel, PauseLease]
affects: [04-02]
---

# Finger inventory and operation lifecycle

`1480aca` and `e581efe` add the fake HTTP contract tests, typed index and pinned loopback session. Labels are joined to occupied slots. An absent index stays unknown. An absent capacity blocks enrolment. Only a confirmed operation obtains session authorisation. Status reads never include the session token.

`716803e` and `ddb62cf` add enrolment, deletion and naming state machines. Completion needs a new matching event and a later slot index. Naming waits for a pause acknowledgement, monitors and renews the pause, verifies the submitted label, then attempts one release on the original session. User cancellation drains a pending send before cleanup. A lost transport may prevent release confirmation.

The first integrated wave passed 62 Swift cases with fake sequences, including 7 client, 8 operation and 6 pause tests. The existing Python suite passed 272 tests. See `phase4/logs/wave1-tests.txt` and `phase4/helper-tests.txt` in external scratch. No running helper, real Keychain or board was used. Native lifecycle and appearance evidence follow in 04-02.
