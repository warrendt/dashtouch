# Password pane contract

Use the [shared macOS spec](../../../docs/design/MACOS-UI-SPEC.md), particularly S-1–5, F-1–8, B-2–6, §8, §9 and L-1–5. One grouped Form in the existing 540 pt toolbar window. General → Integrations → **Password** (`lock.fill`) → Advanced → About. Do not add a menu write action.

## UI Considerations

Show the exact board account in a read-only label. Constrain serial length and wrap without losing the distinguishing suffix. Do not accept free text for the destination. Explain that the stored helper copy changes, not the account password. The only field is masked. Use one action with an ellipsis, then a native confirmation naming the destination and a way to cancel. A field-level reset is distinct from a Settings-wide Save/Cancel bar. No field text in status feedback, diagnostics or accessibility annotations.

| State | Required behaviour |
|---|---|
| Empty | No prefill. Store disabled. |
| Ready | Masked entry. Review opens destination-only confirmation. |
| Identity blocked | Explain missing/invalid, disconnected, conflicting or stale context and offer Re-check. No submission. |
| Saving | Clear the editor, show progress, disable repeat submission. |
| Saved | Confirm only the Keychain update. Explain the helper may take up to five seconds to refresh. |
| Denied | Access refusal and a practical retry step, no OS payload. |
| Error | Fixed remediation message, no prior value retained. |

Use text plus symbols, semantic colours, shared tokens and concise copy. Cancellation returns to an empty field, without implying success. Require offscreen light and dark PNGs of all seven states with synthetic data only.
