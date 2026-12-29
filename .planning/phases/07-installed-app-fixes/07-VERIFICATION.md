---
phase: 07-installed-app-fixes
status: human_needed
mode: read-only evidence review; tests not rerun
---

# Phase 7 Verification

Evidence is held outside the repo; only results are recorded here.

## Checks
| Item | Evidence | Result |
|---|---|---|
| 1 Dock-less host/helper | Installed audit: menu app `LSUIElement` true; embedded helper `LSBackgroundOnly` true; 46 signed binary hashes match. Source: `Info.plist`, `verify_distribution.py`, `check.sh` assert both. | Verified (static) |
| 1 Switch contract | `agent-status` emits `owner` only when frozen; `switch-agent` requires 64-hex `--expect-revision` and rejects `--serial`. Installed status reports owner `checkout`, runtime running, next login on, pin absent. | Verified in source; the switch itself is unrun |
| 2 Identify | `/api/identify` handler and a `no_match` state exist in the helper; Swift client tests exist. | Source present; real touch unverified |
| 3 Startup status | Status renders (checking, fresh, unknown, fault, legacy, stale and others, light and dark) are checksummed. Installed audit reports the real job state. Login-item status from /Applications is not shown by any artifact. | Partial |
| 4 Ring light and parity | Device controls, support tests, paired fixtures and feature-by-feature handoff, including hardware and provisioning limits. | Verified offline |
| 5 Icon | All 10 iconset sizes, 16 to 1024, are correct. | Verified |
| 5 Release | Notarisation Accepted. spctl accepted as Notarized Developer ID. Stapler validated. ZIP is `Dashtouch-0.1.1-macOS-arm64.zip` with a sole root `Dashtouch.app/`, CRC OK and icon present. | Verified |
| Tests | Python 409 passed. Swift 123 tests, 0 failures. | Passed (logs) |

## Final handoff checks
- The external summary includes the parity table and a syntax-checked cask draft with the final archive digest. No tap or public release changes.
- Checked manifests: 118 offscreen renders including Identify, startup, login and ring controls; 14 icon files including all four previews; one post-staple ZIP. All 49 local summary links resolve.
- All 46 signed native hashes and the installed icon match. The original app was already closed; no relaunch or migration. Old bundle retained separately for rollback.

## Owner validations (Warren only)
1. Click "Switch to the built-in helper" and confirm "Loaded and running" and "On at login", and that the Dock shows no Python icon.
2. Reopen the app and confirm Open at login reads correctly from /Applications.
3. Touch the sensor in Identify and confirm the matched slot and name, with no password typed.
4. Change the ring colour and style on the device and confirm the readback.
5. Check the icon in Finder, the Dock and the menu bar.

## Blockers
No delivery blockers. Interactive checks remain with the owner by request.
