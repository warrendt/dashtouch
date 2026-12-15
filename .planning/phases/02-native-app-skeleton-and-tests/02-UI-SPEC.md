# Phase 2 UI contract

Apply the [shared spec](../../../docs/design/MACOS-UI-SPEC.md) and [native handoff](../../research/NATIVE-SKELETON.md). This file records Dashtouch choices only.

## UI Considerations

**Menu:** One 18 pt template symbol, distinguish checking, fresh, attention and unavailable by silhouette. `NSStatusItem` → `NSMenu` → hosted card, separator, Refresh (⌘R), Settings… (⌘,), About Dashtouch, separator, Quit Dashtouch (⌘Q). Use a data model, native commands and live card updates. No popover grid or write controls. See MB-1–4, M-1–6.

**Card:** 310 pt minimum, 14/6 padding, shared tokens. Helper availability and age in header; one divider; Device, Sensor and Typing rows, text plus symbols. Unknown answers never become green. On refresh keep readings and show a small spinner. On error show a plain next step and copy only sanitised text. Keep stale data clearly dated. See K-1–4 and §8.

| Input | Display rule |
|---|---|
| First request failed | “Helper unavailable” and a retry action. Never imply a missing board. |
| Disconnected or ambiguous port | “Not connected” or “Multiple boards”; sensor unchecked, typing unavailable. |
| Pending power cycle | “Power cycle needed” overrides any old healthy sensor reading. |
| Paused | “Paused” takes priority over a healthy typing indicator. |
| `match_denial` present | Explain the last block or interruption without reporting success. Unknown reasons get safe generic text. Mention clearing partial input before retry. |
| `gate` true | “Chunk checks supported”. Capability alone never means typing is safe, the intended field has focus, or a login succeeded. |
| `gate` false or absent | “Chunk checks unconfirmed”. Older helpers may lack the Mac check too. Do not infer protection. |

**Settings:** Retained toolbar window, 540 pt fixed width, 320–640 pt fitting height. Focus and reuse it on repeated opens. General explains refresh behaviour. Integrations shows detected helper and Re-check. Advanced shows sanitised diagnostics. About shows identity and version. Use grouped Forms, semantic colours and labels, native shortcuts, no Save/Cancel. Verify light and dark isolated renders against S-1–5, F-1–8 and L-1–5.
