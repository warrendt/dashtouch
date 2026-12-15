# Helper contract for the Mac app

Source baseline: `3d0f760`, `helper/dashtouch_helper/` unless otherwise noted. These findings describe the existing Python implementation. Native integration and release checks are future work.

## First priority: where a refusal still works

`firmware/dashtouch/dashtouch.ino:237–271,127–175` starts a match exchange after a successful scan. `daemon.py:147–176` refreshes cached credentials, verifies the event, advances the counter, constructs the encrypted reply and calls `send_command`. The current `last_match` is set on the helper side, not an acknowledgement of the destination. `protocol.py:29–41` rejects unauthenticated or replayed events. A valid event that policy denies must still consume its counter.

The Mac can withhold the response before encryption and serial output. With no valid reply the current board times out after about three seconds. After accepting one, the board types immediately, optionally including Return; `TYPED` comes afterwards. There is no destination binding or recall in this exchange. `PAUSE` suppresses future scans, expires after 90 seconds and is cleared on reconnect (`firmware/dashtouch/link.cpp:213–219`, `daemon.py:75–87`). It cannot revoke a pending response. A closed menu or missing app must never disable enforcement.

[Apple TN2150](https://developer.apple.com/library/archive/technotes/tn2150/_index.html) describes secure event input. [Apple DTS](https://developer.apple.com/forums/thread/848711) describes its system-wide state and the lack of a supported owner query. [NSWorkspace.frontmostApplication](https://developer.apple.com/documentation/appkit/nsworkspace/frontmostapplication) identifies an app, not a particular prompt. A secure terminal may have a normal shell or a remote session in front. Treat loginwindow, SecurityAgent, lock UI and secure local sudo as candidates for evaluation, never automatic permission. Even a correct snapshot cannot control later HID focus. Under a strict never-wrong-field requirement, the defensible result on the current transport is refusal, including for apparently good snapshots. This is a material loss of typing functionality; require an explicit decision before rollout. A non-keyboard alternative is investigated separately.

One concrete counterexample: [Terminal’s Secure Keyboard Entry](https://support.apple.com/guide/terminal/use-secure-keyboard-entry-trml109/mac) is a user-selectable menu option. Turning it on does not establish that local `sudo` owns the input. The existing [security note](../../docs/security.md) already identifies wrong-window focus as a limitation of this board.

## What the status card can trust

`webui.py:186–235,394–494` binds IPv4 loopback, normally port 3274. `DASHTOUCH_PORT` can override it and a conflict can move it to an ephemeral port. The helper publishes a token-free `http://127.0.0.1:<port>/` in `~/.dashtouch/webui-url`, preserving another live helper's link. The Host check accepts the loopback literal or `localhost` with the actual port. Prefer the published literal; construct the status path locally. Never follow a redirect or treat the link as an arbitrary URL.

`GET /api/status` needs no session header. HTTP 200 reports a snapshot, **not** proof of a connected board. The handler copies `daemon.state` and adds `slots`, `health` and nullable `last_update_check`. `health()` may refresh credentials inside the daemon. The app needs no direct Keychain access for this read. Use mocks for all checks, even status.

| Fields | Meaning and UI consequence |
|---|---|
| `connected` (bool), `port_problem` (nullable string) | False is a valid snapshot. Multiple candidate ports differ from an absent device. Never show a cached raw sensor value as current when disconnected. |
| `sensor`, `fw`, `cap` (strings), `paused`, `fp_swap_reboot_required` (bool) | Initial values include `unknown` and empty capacity. A pending power cycle means unverified. A paused reader is not necessarily broken. |
| `health[]` | Rows have `id`, `label`, `ok` (bool or null), `state`, `detail`, `fix`. Select by ID. Device: `ok/bad`; sensor: `off` when disconnected, `warn` awaiting power cycle, otherwise `ok` or `bad`. Do not collapse null into failure. Password, pairing and autostart are separate checks. |
| `slots_used` (int array), `slots` (object) | Occupancy comes from the board index, not label count. A slot can have no name. |
| `enroll_stage`, `event_seq`, `last_line`, `last_match`, `hmac_failures`, `settings` | Event and configuration data, including nullable match/settings. Ignore unrelated fields in the skeleton; never dump the response into diagnostics. |

Sources: `daemon.py:28–72,123–145,177–237,286–372,404–459`. There is no board account or snapshot timestamp in the status contract. Timestamp a successful fetch locally.

## Later operations

`webui.py:203–371,404–494` distinguishes token-free status from `GET /api/log` and all POSTs, which require the current `X-DT-Token` (403 on rejection). `GET /api/token` serves the browser session; a fresh token is generated on start. No password route exists. Keep session handling out of the read-only client. For writes, handle restart/denial without blindly replaying a command.

| POST | Contract |
|---|---|
| `/api/enroll` | JSON `slot` 1–200, optional `label` limited to 64 characters. 202 queues work; follow `enroll_stage` and a refreshed `slots_used` for the requested slot. A nonempty pending label is saved only on matching `ENROLL_OK`; `ENROLL_FAIL` clears it. |
| `/api/label` | `slot`, `label` (same limits); 202 after saving. Validate occupancy first. Preserve `added` on rename. |
| `/api/pause` | Boolean `paused`, 202 on dispatch. Verify state. The web client refreshes its pause every 30 seconds and releases it on exit. Include cancellation and focus loss in native tests. |
| `/api/delete` | Removes label before device confirmation; 202 alone cannot establish deletion. Outside the requested skeleton. |
| `/api/settings`, `/api/check-update` | Device preferences (`key`/`value`, 202) and explicit outbound version check (200, inspect `checked`). Neither belongs in automatic refresh. |

`webui.py:19,98–144` owns `~/.dashtouch/labels.json`: string slot keys map to `{label, added}`; legacy strings normalise with `added = 0`. `daemon.py:177–203,219–237` requests a fresh index and prunes orphan labels. `helper/web/app.js:293–298,426–450,604–653,993–1000` picks the lowest free slot, lists unnamed fingers and maps the two touches and lift. Use helper operations rather than competing file writes.

## Keychain identities, never values

`keychain.py:10–28,45–105`, `cli.py:321–350,409,662`, `daemon.py:17–38,97–120,287–295,463–473`:

| Generic-password service | Account | Responsibility |
|---|---|---|
| `DashboardTouch` | Effective board serial (`--serial` or `daemon.DEFAULT_SERIAL`) | Only password destination. Updating this item does not change the Mac account password. |
| `DashboardTouch-pairing` | Board serial | Pairing key represented as hex. Leave untouched. |
| `DashboardTouch-session` | `session` | Running helper's session, separate from both board items. Leave management to the helper. |

The CLI uses an updating generic-password write and checks its result. Its reader strips surrounding whitespace. The daemon caches for five seconds and clears both cached board values on a read failure. A positive password health row cannot prove equality or successful login. Before native writes, resolve the effective account without guessing from a USB path, check whitespace semantics and prove cross-process access with fakes or isolated dummy items. Never retrieve a user's stored value to prefill or verify a field.

## Login state

`launchd_template.plist:6–19`, `cli.py:37–41,93–125,595–654`, `daemon.py:360–370,463–469`: the per-user `com.dashtouch.helper` job runs the Python module with RunAtLoad and KeepAlive. Preserve `DASHTOUCH_SERIAL_PORT` if set. Install writes the plist, boots out any old registration, bootstraps and checks registration. Uninstall boots out and checks registration **without removing the plist**. Health only tests file existence. Plan independent checks for persistent configuration and current registration; prove disable survives a simulated login.

## Evidence boundaries

Existing `helper/tests/test_{webui,daemon,keychain,cli}.py` cover fake HTTP responses, health transitions, label handling, mocked credential calls and mocked LaunchAgent commands. `helper/tests/conftest.py` redirects files and guards against the real Keychain. The external evidence folder holds the selected test results and source checks. No live device, account access, Swift UI, signing or login behaviour was tested.
