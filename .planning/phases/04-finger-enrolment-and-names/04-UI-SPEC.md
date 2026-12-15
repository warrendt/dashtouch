# Fingers UI contract

Use the shared [macOS spec](../../../docs/design/MACOS-UI-SPEC.md) §§2–4 and 6–9. The sixth toolbar arrangement is General, Integrations, Password, Fingers, Advanced, About. Use `touchid` for Fingers. One retained window, grouped Forms, native buttons, semantic text and symbols, selectable, scrolling slot rows. Keep the status menu read-only with a fourth row showing enrolled count. Stale and disconnected states must not imply a current empty board.

## UI Considerations

- Show slot number and label, with “Unnamed” and a Name… action for blank or missing labels. Show used and capacity, sensible empty/full states and an explanation when actions are unavailable.
- Confirm enrolment for a specific slot; one progress surface for place, lift, same finger, checking, success, failure and timeout. Cancel must not suggest a device-side undo. After verified success, offer Name… as a separate action. No automatic naming or write.
- Confirm the pause before editing; show pause status in the naming sheet. Cancel and dismissal release it. Saving previews the target slot and new name. Delete… names the slot and consequences, and uses destructive styling with a safe default. Never surface raw payloads or errors.
- Use the existing hidden-window render harness. Light and dark PNGs for four list states, six enrolment states, rename and delete confirmation; verify size, visibility, SHA-256 and the menu count. Do not open desktop windows.
