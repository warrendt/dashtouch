# Distribution research · 2026-12-16

## Packaging and migration

The Phase 5 local CLI locator is tied to a checkout. An arm64 PyInstaller 6.22.3 console `EXE` with `COLLECT` and `BUNDLE` packages CPython 3.12, pyserial and cryptography without runtime extraction or a Python dependency on the destination Mac. Keep the resulting background-only application under `Contents/Helpers/`, a standard [nested code location](https://developer.apple.com/library/archive/technotes/tn2206/_index.html). See [PyInstaller notes](https://pyinstaller.org/en/stable/feature-notes.html). An isolated scratch environment and dependency check are recorded externally. Context7 was unavailable due to quota; vendor documentation, SDK headers and tool help were consulted directly.

- `webui.py` needs three web files and `cli.py` needs the launch template. Limit packaging to explicit resources. Disable checkout-only setup and firmware provisioning commands in frozen mode. The CLI's ordinary `password` path must continue to use the existing file-based Keychain item without passing the entry on the command line.
- LaunchAgent arguments for the installed build are the absolute nested executable and `run`, not the current interpreter and `-m`. Lock a real file rather than a virtual module path. Do not broaden the managed-plist guard. A previous checkout job must be removed by its matching installer first. That operation keeps the existing port pin. The owner installs and updates at the same path and restarts the helper explicitly, never during this build.
- The host must verify the nested executable relative to itself, its identifier, valid signature and matching Developer ID team. No fallback to PATH, an environment variable, launch job or local Python. Keep the three fixed CLI operations, bounded response, timeouts and explicit confirmation. Keep `DashboardTouch` scoped to the exact effective board serial. No access-group, ACL or Keychain migration.

## Release and login

The installed SDK exposes `SMAppService.mainApp`, registration, removal and status including pending approval. The adapter remains opt-in. Fake the service for all tests. Use a direct-distribution hardened app with no additional entitlements. Preserve library validation by signing all nested code with the same identity, inside out. Keep real signing/account work at the coordinator only.

## Validation Architecture

Use fake-only XCTest/pytest plus resource checks on the frozen CLI, never a real daemon launch. Validate signatures deeply and strictly, verify timestamps, authority and entitlement output, submit the ZIP and retain the JSON log. [Apple's workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) requires stapling the app, not the ZIP. Re-archive, extract under scratch and repeat verification including Gatekeeper. Account blockers stop the run. Real login, Keychain permissions and interactive hardware validation belong to the owner.
