---
phase: 06-distribution
status: passed
verified: 2026-12-16
score: 3/3
---

# Phase 6 verification · local arm64 distribution

Evidence is relative to the private `phase6/` scratch folder. Identity, submission and process details stay outside Git.

| Requirement | Result |
|---|---|
| DIST-01 | `signing/summary.txt`, both `*-dvv.txt` and `*-entitlements.txt` confirm signing policy. `signing/submission.json` and `signing/notary-log.json` agree on acceptance. The log matches the original submission ZIP hash. `signing/extracted-verification.txt` confirms the stapled final copy and Gatekeeper's Notarized Developer ID verdict. `audit/release-verification.txt` compares pre-staple and extracted code hashes. |
| DIST-02 | `audit/staged.txt` and `audit/rejection-controls.txt` check resources, links, deployment targets, dependencies and unwanted files. Offline console checks passed outside the checkout before and after release assembly. The digest-pin test was replaced by relocation and trust-rejection cases. API, migration and Keychain tests used fakes. |
| DIST-03 | Opt-in status, consent, drift, approval, cancellation and unavailable behaviour were tested without changing real login items. `audit/reject-live-fixtures.txt` checks the live-adapter guard. Six new appearance pairs were verified. |

93 XCTest cases, 363 pytest cases and 104 checksummed PNGs passed. See `logs/swift-tests.txt`, `logs/helper-tests.txt`, `audit/test-coverage.txt` and `render-verification.txt`. The real LaunchAgents listing, helper plist digest and process identity matched before and after (`audit/helper-untouched.txt`).

Desktop launch, interactive login, permission prompts, serial hardware and physical enrolment are owner checks. No public release or cask was produced.
