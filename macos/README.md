# Dashtouch for macOS

The macOS 15+ accessory shows device, sensor, typing and enrolled-slot status. Settings can manage fingers and login startup through the Python helper and update the helper's stored Mac password directly in Keychain. The helper still owns the serial port, pairing, labels and login job.

The client re-reads the helper's published `~/.dashtouch/webui-url` before each check. Only a missing file falls back to `http://127.0.0.1:3274/`. Invalid links, redirects, timeouts and malformed responses fail the check. The card keeps the last successful readings and marks them stale if a later check fails.

**“Chunk checks supported” is a firmware capability**, not evidence that a particular field has focus, that typing is permitted or that a login worked. An absent or false `gate` is shown as unconfirmed. See [typing limits](../docs/security.md).

The app refreshes on launch, when opening the menu, every two seconds while the menu is visible, and on Refresh (⌘R). Device and Advanced refresh while selected. Settings (⌘,) and About share one toolbar window. The selected pane survives closing the window until the app quits. Quit (⌘Q) ends only the menu app.

## Installing or updating on Apple Silicon

Verify the supplied SHA-256, extract the ZIP and place the whole `Dashtouch.app` in a stable location such as `/Applications` before enabling startup. The nested `Contents/Helpers/DashtouchHelper.app` includes the Python runtime, dependencies and web assets. No checkout or separate Python installation is required. Leave the nested app in place.

If a development helper is installed, choose **General → Check Status → Switch to the built-in helper**. Review and confirm once. The signed helper checks the current job against the development template and reviewed revision. It unloads the old job, preserves the serial-port pin and installs its own direct background executable. Check for **Loaded and running** and **On at login**. If verification fails, recheck the current state before retrying. A foreign or modified job requires manual review. Pairing stays in the existing Keychain. A new board needs its own pairing build and upload from a development checkout on the intended Mac; the app does not include Arduino tools.

On a clean installation choose **General → Check Status → Start helper at login**. Review and verify the job. For an offline diagnostic, run the nested `Contents/Helpers/DashtouchHelper.app/Contents/MacOS/dashtouch` executable with `self-check`. The host verifies the code signatures, expected identifiers and matching Developer ID team before issuing helper startup commands.

For an update, verify the new archive first. Disable helper startup using the previous installation, quit, replace the entire app at the same path, then reopen and re-enable the helper. Verify the port pin and both status readings. Do not move or remove an app with its job still enabled: the plist uses the absolute executable path.

## General → Startup

Choose **Check Status** to inspect `com.dashtouch.helper`. Opening the app or Settings, menu polling and ordinary Refresh do not run launch-service commands. Before the first inspection, the menu can show the helper’s file-presence hint. It cannot determine registration from a reachable HTTP endpoint: a manually started helper can respond too.

- **Helper now** distinguishes a loaded and running job, a loaded job that isn't running, and an unloaded job. An inconclusive inspection stays unknown.
- **Next login** reports whether the helper's managed LaunchAgent plist is installed. This is configuration, not a guarantee that macOS will allow startup. The two rows reflect the last explicit inspection. Check again after making changes elsewhere.
- **Start helper at login** previews the effect before committing. Enabling may restart a loaded helper. Disabling unloads it and removes its verified login file. Cancel makes no change. A stale preview, unsafe file or uncertain inspection blocks the operation. After an attempt the app checks both states, even if the command failed. Repair and Unload are separate confirmed actions, never automatic retries.

The installer preserves `DASHTOUCH_SERIAL_PORT` unless the CLI explicitly supplies another port. Disabling saves only that pin in the owner-only `~/.dashtouch/agent-port` file before removing the plist, so a later reinstall can restore it. If this fails, the helper keeps the original login file. A manually edited, foreign or redirected plist needs manual review before the app can manage it.

**Open Dashtouch at login** is separate and off by default. The helper can run without a visible menu app. Check Status reads the existing menu-app preference without changing it. A verified Developer ID host can request a change through `SMAppService.mainApp` only after confirmation. If approval is pending, check System Settings → General → Login Items and then Check Status again.

## Fingers

**Settings → Fingers** lists the sensor’s occupied slots. A slot without a label appears as **Unnamed**. The menu shows the count, never names. Refresh if the helper has not reported an index or capacity yet.

- **Identify…** requires the updated helper. Confirm, wait for the touch prompt and touch once. A verified match highlights the slot and name without sending a password. The app stops prompting after 25 seconds; the helper expires the session at 30 seconds. Normal typing can resume when the session ends. This differs from the naming pause, which prevents scans entirely.
- **Enrol Finger…** shows the lowest free slot for confirmation. Place a finger, lift it, then place the same finger again. The app waits for a matching completion event and checks a later index before offering to name the new finger. Cancelling stops monitoring, not a command the board has already received. If you cancel or time out, refresh before trying again.
- **Name… / Rename…** asks to pause matching. The editor is available only after the helper reports a pause. Review the new name and slot, then save. Names are local to the helper; they are not written directly by the app. The existing helper may include names in its activity history.
- **Delete…** is irreversible. Cancel is the default. The helper removes the name before the sensor replies, so a failed deletion can leave an unnamed fingerprint. The app waits for matching confirmation and an updated index without the slot.

Only a confirmed operation starts a token-bearing session. It uses the existing local helper, keeps the token in memory and never automatically retries a command. The app checks the board serial when available. The helper has no atomic reservation, operation ID or pause ownership ID. Use one client at a time and don't switch boards mid-operation.

The app checks the pause while editing and requests renewal every 25 seconds. Saving, cancelling, losing app focus, leaving the pane, closing Settings and quitting all end the edit. An orderly quit waits up to eight seconds for pending work and cleanup. If the helper is unreachable or the board changes, the app cannot guarantee immediate resume. Re-check the status. Board firmware auto-resumes 90 seconds after the last successful pause refresh. See [the existing protocol](../docs/protocol.md#pause).

## Device and Advanced

**Automatic USB selection** uses the native ESP32-S3 VID/PID `303A:1001` and ignores unrelated USB serial devices and the known ROM debug interface. An explicit port pin takes priority. If you have several boards, first connect only the paired one and use **Fingers → Identify** with an enrolled finger. After a verified match, the helper saves a local routing hint scoped to that pairing. It follows the board across USB port changes. The menu and Checkup report when it selects a previously paired board. If there is no unique match, connect one at a time. A remembered USB identity does not authorise typing or verify a new session. The flash picker still requires you to choose the intended board.

**Pairing and typing are separate checks.** Enrolment stores a template on the sensor. A verified signed match confirms pairing for the current connection. A rejected signature shows “This board isn't paired with this Mac”. Plug in the paired board or open **Advanced → Pair this board** for the development-toolchain steps. Replacing a pairing rotates this Mac's key before the build. A timeout alone does not establish a mismatch.

**Unsupported window** means the helper refused to type. Use Identify to test a finger without typing. For an unlock test, focus the unlock field in the locked Apple Passwords app or a supported secure login prompt. The gate checks secure input and the foreground process, not the specific field. If you see an invalid status response, check the current helper in General and refresh. Do not rotate a key to resolve a focus or transport error.

**Device** shows the ring, its status colours and firmware settings. Choose Off or one of seven idle colours, then Steady or Breathing. There is no separate brightness setting. Review changes to automatic Return and confirm each change. The app checks for the new value after sending it. Change the sensor pin orientation only to match the wiring; power-cycle afterwards.

**Advanced** provides Checkup, firmware version, troubleshooting, recent activity and an explicit upstream update check. Test Board checks USB communication and firmware test vectors; it cannot verify a pairing key. A stored local key alone is not proof of a match. Identify uses the existing authenticated match protocol. The app displays recognised activity only and stops requesting events when the sheet closes.

## Password settings

**Settings → Password** shows the `DashboardTouch` item and the complete account reported by the running helper. This changes the helper's stored copy, not the Mac login password. A helper that predates `board_serial` must be updated and restarted before the pane can identify its destination. Disconnected boards, ambiguous ports, expired readings and unsupported serials block entry. Use **Re-check** after resolving the issue.

The app accepts the exact configured serial, including a `--serial` override, up to 64 printable ASCII bytes without leading or trailing spaces. It does not guess an account from a USB port. After 60 seconds the pane requires a fresh identity check. Confirming **Store Password…** triggers another independent status read. If the account has changed, the app clears the entry and stops. Loopback is not peer authentication; the check and system write cannot be atomic.

The field starts empty. There is no reveal control or read-back. The helper strips outer whitespace and the firmware can type 1–127 printable ASCII bytes, so the pane rejects incompatible input instead of modifying it. The confirmation shows the item and account only. The helper can take up to five seconds to use a saved copy. A successful write does not prove login or the helper's permission to read the new item.

Cancelling, closing Settings or switching panes clears the editor and revokes any pending check. A system write already in progress cannot be rolled back by closing the window. Swift and the OS may make internal copies; clearing application state does not guarantee erasure of all memory.

## Local verification

From the repo root, set `SCRATCH` to a fresh private absolute directory outside the checkout and home. Set `FREEZE_PY` to an isolated arm64 CPython 3.12 interpreter with the [pinned build dependencies](../helper/freeze-requirements.txt). Choose a standalone runtime targeting macOS 15 or earlier and verify the freezer wheel against its official PyPI SHA-256. Supply the [pyserial 3.5 licence](https://raw.githubusercontent.com/pyserial/pyserial/v3.5/LICENSE.txt) at `$SCRATCH/audit/pyserial-license.txt`; the freezer checks its hash. Then run:

```sh
sh macos/check.sh audit
sh macos/check.sh all
sh helper/freeze.sh
sh macos/check.sh bundle
sh macos/verify-distribution.sh staged
```

`audit` checks password-handling files and rejects live adapters in fixtures. `all` runs the synthetic XCTest suite with fake HTTP, scripted command responses, controlled time and in-memory Keychain drivers. `bundle` assembles the app before release signing and runs the offscreen render tests. Build products, logs, isolated preferences and paired PNGs stay under `SCRATCH`.

Staging is not distribution. With release authorisation, sign embedded libraries and extensions, the helper application, then the host with the same Developer ID Application identity, hardened runtime, secure timestamp and no additional entitlements. Use `codesign --verify --deep --strict` for verification, not deep signing. Run `sh macos/verify-distribution.sh signed` before submission. Archive with `ditto`, submit the ZIP using the approved stored profile and require an accepted log matching that ZIP. Staple and validate the app, then create a new ZIP. Verify its checksum and extract to `$SCRATCH/extracted/Dashtouch.app`. `sh macos/verify-distribution.sh extracted` checks the contents, signed binary hashes, ticket and Gatekeeper assessment. Distribute only the post-staple ZIP. See [Apple's notarisation workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).
