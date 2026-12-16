---
phase: 06-distribution
plan: "03"
status: complete
requirements-completed: [DIST-01]
---

# Release result

The staged bundle contains the accessory, nested helper, Python runtime and notices. The local checkout locator is gone. Staging caught a development toolchain search path; assembly now removes that path before signing. Missing resources, an escaped executable and unwanted development files failed negative checks.

All 46 native targets passed same-team Developer ID, hardened runtime and timestamp checks. Both app entitlement dumps were empty. Apple accepted the submission without issues. The app was stapled, re-archived and verified from a fresh scratch extraction. Code hashes, explicit requirements, strict signature verification, ticket validation, helper offline checks and Gatekeeper all passed. The submission and final archives have different hashes by design.

No publication, installation, device operation or real login changes occurred. See [verification](06-VERIFICATION.md) and [owner instructions](../../../macos/README.md#installing-or-updating-on-apple-silicon).
