---
phase: "06"
slug: distribution
status: validated
nyquist_compliant: true
wave_0_complete: true
---

# Distribution verification boundary

Complete under the authorised noninteractive scope. See [the release evidence](06-VERIFICATION.md).

| Requirement | Evidence gate |
|---|---|
| DIST-02 | Python fake home, fake jobs and mock credentials. Frozen data, fixed console entry point, safe location, tamper/identity rejection, same-path upgrades and port retention. No real installation. |
| DIST-03 | Swift tests exercise the protocol only, including disabled defaults, opt-in, cancellation, removal, approval and unavailable. Synthetic light and dark Settings and confirmation renders with verified digests. |
| DIST-01 | At least 89 XCTest and 346 pytest passes. A clean staged bundle, matching signer and hardened/timestamped native components, no unnecessary entitlements. Verify deep/strict, notarise the submission ZIP, inspect the JSON log, staple the app, then verify the re-extracted final ZIP and assess Gatekeeper. |

Use the isolated scratch environment and immutable input list. No GUI, device, live job or Keychain-item tests. Signing tools use the existing user identity and the preconfigured profile by name only. A user-action blocker stops all release work, with the error preserved and no claim of delivery. Require matching before/after agent files, process and remote refs. The owner performs interactive first-run checks separately.
