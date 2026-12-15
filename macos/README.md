# Dashtouch for macOS

The macOS 15+ accessory shows the Python helper's device, sensor and typing status. It reads `GET /api/status` only. The existing helper still owns the serial port, credentials, enrolment and login job.

The client re-reads the helper's published `~/.dashtouch/webui-url` before each check. Only a missing file falls back to `http://127.0.0.1:3274/`. Invalid links, redirects, timeouts and malformed responses fail the check. The card keeps the last successful readings and marks them stale if a later check fails.

**“Chunk checks supported” is a firmware capability**, not evidence that a particular field has focus, that typing is permitted or that a login worked. An absent or false `gate` is shown as unconfirmed. See [typing limits](../docs/security.md).

The app refreshes on launch, when opening the menu, every five seconds while the menu is visible, and on Refresh (⌘R) or Re-check in Integrations. Settings (⌘,) and About share one toolbar window. The selected pane survives closing the window until the app quits. Quit (⌘Q) ends only the menu app.

## Local verification

From the repo root, set `SCRATCH` to an existing, private, absolute directory outside the checkout and home. Then run:

```sh
sh macos/check.sh all
sh macos/check.sh bundle
```

`all` runs the full synthetic XCTest suite. `bundle` builds a local unsigned `Dashtouch.app`, validates its metadata and executable, and runs the offscreen render tests. The script puts build products, test logs, isolated preferences and paired PNGs under `SCRATCH`. The image checks use SwiftUI content and hidden windows. They do not show the live status bar or interact with a running helper.

The unsigned bundle is a build artefact. Signing, notarisation and installed launch checks belong to the distribution phase.
