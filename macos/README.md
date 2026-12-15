# Dashtouch for macOS

The macOS 15+ accessory shows device, sensor, typing and enrolled-slot status. Settings can manage fingers through the Python helper and update the helper's stored Mac password directly in Keychain. The helper still owns the serial port, pairing, labels and login job.

The client re-reads the helper's published `~/.dashtouch/webui-url` before each check. Only a missing file falls back to `http://127.0.0.1:3274/`. Invalid links, redirects, timeouts and malformed responses fail the check. The card keeps the last successful readings and marks them stale if a later check fails.

**“Chunk checks supported” is a firmware capability**, not evidence that a particular field has focus, that typing is permitted or that a login worked. An absent or false `gate` is shown as unconfirmed. See [typing limits](../docs/security.md).

The app refreshes on launch, when opening the menu, every five seconds while the menu is visible, and on Refresh (⌘R) or Re-check in Integrations. Settings (⌘,) and About share one toolbar window. The selected pane survives closing the window until the app quits. Quit (⌘Q) ends only the menu app.

## Fingers

**Settings → Fingers** lists the sensor’s occupied slots. A slot without a label appears as **Unnamed**. The menu shows the count, never names. Refresh if the helper has not reported an index or capacity yet.

- **Enrol Finger…** shows the lowest free slot for confirmation. Place a finger, lift it, then place the same finger again. The app waits for a matching completion event and checks a later index before offering to name the new finger. Cancelling stops monitoring, not a command the board has already received. If you cancel or time out, refresh before trying again.
- **Name… / Rename…** asks to pause matching. The editor is available only after the helper reports a pause. Review the new name and slot, then save. Names are local to the helper; they are not written directly by the app. The existing helper may include names in its activity history.
- **Delete…** is irreversible. Cancel is the default. The helper removes the name before the sensor replies, so a failed deletion can leave an unnamed fingerprint. The app waits for matching confirmation and an updated index without the slot.

Only a confirmed operation starts a token-bearing session. It uses the existing local helper, keeps the token in memory and never automatically retries a command. The app checks the board serial when available. The helper has no atomic reservation, operation ID or pause ownership ID. Use one client at a time and don't switch boards mid-operation.

The app checks the pause while editing and requests renewal every 25 seconds. Saving, cancelling, losing app focus, leaving the pane, closing Settings and quitting all end the edit. An orderly quit waits up to eight seconds for pending work and cleanup. If the helper is unreachable or the board changes, the app cannot guarantee immediate resume. Re-check the status. Board firmware auto-resumes 90 seconds after the last successful pause refresh. See [the existing protocol](../docs/protocol.md#pause).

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

`audit` inventories source locations without printing source text, and rejects forbidden sinks in password-handling files and live adapters in tests. Review indirect flows separately. `all` runs the synthetic XCTest suite with fake HTTP, scripted command responses, controlled time and in-memory Keychain drivers. `bundle` builds a local unsigned `Dashtouch.app`, validates its metadata and executable, and runs the offscreen render tests. The script puts build products, test logs, isolated preferences and paired PNGs under `SCRATCH`. The image checks use SwiftUI content and hidden windows. They do not show the live status bar or interact with a running helper.

The unsigned bundle is a build artefact. Signing, notarisation and installed launch checks belong to the distribution phase.
