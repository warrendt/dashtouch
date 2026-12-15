# Native skeleton handoff · Phase 2

The revised brief moves the original app skeleton behind the helper safety gate. These design decisions preserve its scope for Phase 2. The [shared spec](../../docs/design/MACOS-UI-SPEC.md) is authoritative. The [helper contract](SUMMARY.md) defines the data source.

## First working path

1. **MENU-01:** Start a macOS 15+ accessory app with one retained `NSStatusItem`, a native `NSMenu` and an 18 pt template symbol. Use different shapes for checking, healthy, attention and unavailable. Build items from a testable menu model in [`menuNeedsUpdate(_:)`](https://developer.apple.com/documentation/appkit/nsmenudelegate/menuneedsupdate(_:)). Host only the SwiftUI status card in an [`NSHostingView`](https://developer.apple.com/documentation/swiftui/nshostingview). Start with a fake snapshot. Order: card, separator, Refresh ⌘R, Settings… ⌘,, About Dashtouch, separator, Quit Dashtouch ⌘Q. Quit stops app work only. See MB-1–3, M-1–6.
2. **STAT-01:** Replace the fake with a read-only client behind the same interface. Resolve a fresh, tokenless `http://127.0.0.1:<port>/` link on each attempt. Validate the entire origin, decimal port 1–65535, no user info, query, fragment or extra path. Use the fixed 3274 default when absent. Reject malformed links and [decline redirects](https://developer.apple.com/documentation/foundation/urlsessiontaskdelegate/urlsession(_:task:willperformhttpredirection:newrequest:completionhandler:)). Request only `GET /api/status` with a bounded timeout. Decode just the necessary fields; ignore unrelated additions, reject malformed required data. Never surface raw responses. Test via an injected link reader and transport, without the user's files, live network or Keychain.
3. **STAT-02:** One observable store owns the current fetch, last successful snapshot and clock. Fetch on launch, menu opening and Refresh. Coalesce concurrent requests, reject superseded responses and refresh periodically only while open. Stop the timer on close. A failed read never advances the success timestamp. Distinguish helper failure from a valid disconnected snapshot. Keep the open card live without rebuilding native commands mid-interaction.
4. **PREF-01:** Use one retained toolbar-style `NSTabViewController` hosting SwiftUI grouped Forms, per S-2. Activate the accessory app first. Restore the selected pane from an injectable preferences store; About selects the About pane in that window. Title follows selection. Fixed 540 pt width, fitting height 320–640 pt, scroll beyond. General explains refresh behaviour, Integrations shows helper detection and Re-check, Advanced shows sanitised diagnostics and About shows identity/version. Avoid inactive future controls.

## Readings and evidence

Use one set of design tokens. Minimum card width 310 pt, padding 14/6, semantic colours, text plus symbols, one divider. Show Device, Sensor and a concise typing-policy indicator when available. Never equate healthy hardware or a saved password with typing permission. Treat an older helper with no policy data as unverified. Do not infer safety from the absence of a recent denial.

| Fixture or interaction | Expected result |
|---|---|
| First load / subsequent refresh | Checking initially; later retain good readings and show a small progress indicator. |
| Connection refused, timeout, invalid JSON or non-200 | Unavailable with retry if never successful. Otherwise stale pill and age of the retained reading. Copy only sanitised explanations. |
| Disconnected plus cached `sensor: ok` | Device disconnected; sensor unchecked. Distinguish ambiguous ports. |
| Connected plus sensor health `warn`, `bad`, `ok` or missing | Respect power-cycle warning, failure, healthy or unknown respectively. Never present null `ok` as success. Indicate pause separately. |
| Recovery / racing completions | Only the newest eligible success clears stale state and updates the timestamp. |

**TEST-01:** Cover endpoint rejection and alternate ports, fixture decoding, all transitions above, command order and routing, timer lifetime, one-window focus and pane restoration. Use a fake clock and in-memory preferences. Capture light and dark menu and pane renders in an isolated harness. Save evidence outside Git per the brief. No signed-in GUI automation. No password entry, helper mutation, enrolment or login management in the skeleton.
