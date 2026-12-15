# Dashtouch for macOS

The macOS 15+ accessory shows the Python helper's device, sensor and typing status. Its only HTTP operation is `GET /api/status`. Settings can update the helper's stored Mac password directly in Keychain. The helper still owns the serial port, pairing, enrolment and login job.

The client re-reads the helper's published `~/.dashtouch/webui-url` before each check. Only a missing file falls back to `http://127.0.0.1:3274/`. Invalid links, redirects, timeouts and malformed responses fail the check. The card keeps the last successful readings and marks them stale if a later check fails.

**“Chunk checks supported” is a firmware capability**, not evidence that a particular field has focus, that typing is permitted or that a login worked. An absent or false `gate` is shown as unconfirmed. See [typing limits](../docs/security.md).

The app refreshes on launch, when opening the menu, every five seconds while the menu is visible, and on Refresh (⌘R) or Re-check in Integrations. Settings (⌘,) and About share one toolbar window. The selected pane survives closing the window until the app quits. Quit (⌘Q) ends only the menu app.

## Password settings

**Settings → Password** shows the `DashboardTouch` item and the complete account reported by the running helper. This changes the helper's stored copy, not the Mac login password. A helper that predates `board_serial` must be updated and restarted before the pane can identify its destination. Disconnected boards, ambiguous ports, expired readings and unsupported serials block entry. Use **Re-check** after resolving the issue.

The app accepts the exact configured serial, including a `--serial` override, up to 64 printable ASCII bytes without leading or trailing spaces. It does not guess an account from a USB port. After 60 seconds the pane requires a fresh identity check. Confirming **Store Password…** triggers another independent status read. If the account has changed, the app clears the entry and stops. Loopback is not peer authentication; the check and system write cannot be atomic.

The field starts empty. There is no reveal control or read-back. The helper strips outer whitespace and the firmware can type 1–127 printable ASCII bytes, so the pane rejects incompatible input instead of modifying it. The confirmation shows the item and account only. The helper can take up to five seconds to use a saved copy. A successful write does not prove login or the helper's permission to read the new item.

Cancelling, closing Settings or switching panes clears the editor and revokes any pending check. A system write already in progress cannot be rolled back by closing the window. Swift and the OS may make internal copies; clearing application state does not guarantee erasure of all memory.

## Local verification

From the repo root, set `SCRATCH` to an existing, private, absolute directory outside the checkout and home. Then run:

```sh
sh macos/check.sh audit
sh macos/check.sh all
sh macos/check.sh bundle
```

`audit` inventories source locations without printing source text, and rejects forbidden sinks in password-handling files and live adapters in tests. Review indirect flows separately. `all` runs the synthetic XCTest suite with in-memory Keychain drivers. `bundle` builds a local unsigned `Dashtouch.app`, validates its metadata and executable, and runs the offscreen render tests. The script puts build products, test logs, isolated preferences and paired PNGs under `SCRATCH`. The image checks use SwiftUI content and hidden windows. They do not show the live status bar or interact with a running helper.

The unsigned bundle is a build artefact. Signing, notarisation and installed launch checks belong to the distribution phase.
