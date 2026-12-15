# Phase 3: Password storage - Research

**Researched:** 2026-12-15 · **Branch:** `yd-esp32-s3` (verified) · **Confidence:** MEDIUM
Context7 quota was exhausted. Sources: the downloaded Security header excerpt and repository code. No live queries, items or accounts were touched.

## Summary
Write the entry from a SwiftUI `SecureField` straight to the Keychain with `SecItemUpdate`, falling back to `SecItemAdd` (generic password, service `DashboardTouch`, account = effective board serial). The status payload has no serial today, so extend it read-only with `board_serial`. Block the write unless that value is present and consistent.

**Primary recommendation:** add `board_serial` to `/api/status`, decode it in `StatusClient`, and gate an injected write-only Keychain interface on it. Tests use mocks only.

## Effective account
- The helper reads the secret with `keychain.get_password(self.serial_number)` [VERIFIED: helper/dashtouch_helper/daemon.py:139].
- The serial comes from `args.serial or daemon_mod.DEFAULT_SERIAL` [VERIFIED: helper/dashtouch_helper/cli.py:409], and `--serial` is the override flag [CITED: cli.py:662]. The app cannot infer an override, so it must read the value from the running helper.
- The status handler copies `daemon.state` and adds slots, health and update-check (`webui.py:215–219`). Add `board_serial` directly from `daemon.serial_number` (`daemon.py:39`). Do not infer it from the physical USB port.
- Swift: treat a missing, empty, invalid or non-scalar identity as blocked, including an older helper. Allow bounded printable serial identifiers including common custom separators. Keep the exact value; never trim or case-fold. Reject ambiguous ports, disconnected boards and stale reads. Fetch again after confirmation and compare before the write.
- Confirm service and full board account, never just a suffix. Never show the entry. No prefill: the app never requests item data.

## Write-only Keychain fit
- Flow: `SecItemUpdate` (query: class, service, account; attributes: `kSecValueData`), then `SecItemAdd` on `errSecItemNotFound`. This mirrors `add-generic-password -U` [VERIFIED: keychain.py:62]. `SecItemUpdate` takes a query plus attributes and returns an `OSStatus` only [CITED: keychain-selection.txt:75-89].
- Target the helper's file-based default keychain. [Apple TN3137](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains) describes the distinction from the data protection keychain. Scope updates with `kSecMatchSearchList` and creations with `kSecUseKeychain` to the same default keychain reference. `SecKeychainCopyDefault` is deprecated but retrieves a keychain reference only. No item lookup, sync attributes, access groups or ACL changes.
- An unsigned app updating an existing item may prompt or be denied. Map cancellation, access denial and unexpected errors to fixed states without forwarding OS payloads. Do not retry except a bounded duplicate race. Verify via mocks.
- The helper strips surrounding whitespace on read (`keychain.py:79`); firmware accepts 1–127 printable ASCII bytes (`firmware/dashtouch/typing_gate.h`). Reject incompatible input with fixed copy. Store validated bytes unchanged.
- Success proves a write, not a login. UI copy: the helper may take up to 5 seconds to notice [VERIFIED: daemon.py:36 `_CREDENTIAL_TTL = 5.0`].

## Clearing and lifecycle
- Hold the entry only in view-model state. Never use `@AppStorage`, `@SceneStorage`, UserDefaults, files, logs, pasteboard, requests or the CLI.
- Clear on save (success or failure), cancel, window close and pane switch. Zero any `Data` copy; a Swift `String` cannot be guaranteed wiped, so record that as a known limit.
- No `print`, `Logger` or error text that interpolates the entry; no reveal toggle; no `.onChange` that forwards the value.
- Saving disables the button and ignores repeat taps. A completion arriving after cancel or close must not repopulate state.

## Validation Architecture
| Property | Value |
|---|---|
| Framework | XCTest, Swift 6 (`macos/Package.swift`, target `DashtouchCoreTests`); helper uses pytest |
| Quick run | Isolated `macos/check.sh` with the targeted test class |
| Full run | Swift suite plus the helper pytest suite, both with counts saved to scratch |

| Behaviour | Test |
|---|---|
| `board_serial` exposed, no secret in payload | pytest on the status handler with a fake daemon |
| Missing, malformed, ambiguous or changed identity blocks write | view-model test with mock status |
| Create, update, denial, cancel, generic error | mock writer with scripted `OSStatus` |
| Validation rules | pure-function tests |
| Entry cleared on save, cancel, close | view-model assertions |
| Write semantics | Injected driver under the real writer, including the default-keychain selection and error statuses. No live Keychain operations. |
| No leak | grep over Sources for logging, UserDefaults, file or request use near the field |
| Seven states | offscreen light and dark renders: empty, ready, identity blocked, saving, saved, denied, error |

## Don't hand-roll / pitfalls
- Never hand the entry to `security`, the helper, the CLI or HTTP. The identity-only read has no entry parameter.
- A helper restart is needed to serve `board_serial`; an old helper must degrade to blocked.
- Legacy keychain access control may deny an unsigned app until phase 6 signing.

## Assumptions Log
| # | Claim | Risk if wrong |
|---|---|---|
| A1 | Unsigned app may be prompted or denied when updating a `security`-created item | Denied path may dominate until signing |
| A2 | An app-created item's default access policy permits the helper to read it | Mock-only results do not prove real access or absence of an OS prompt |
