# Startup in General Settings

Use [the shared spec](../../../docs/design/MACOS-UI-SPEC.md), especially K-2, S-1–5, F-1–8, B-1–6, §§8–9 and L-1–5. Keep the six existing toolbar tabs. Place Startup above Refresh and Keyboard Shortcuts in General, within the fixed 540 pt window and 640 pt height limit. A grouped Form scrolls as needed.

## UI Considerations

- Separate **Helper now** and **Next login** rows with text and symbols. Include explicit **Check Status**. Explain an unchecked result and distinguish a loaded but idle job, a missing plist and a non-running job with a valid plist. One is not proof of the other.
- **Start helper at login** is a switch backed by confirmed state. Explain any restart or stop and the preserved port pin in the confirmation. Cancel never mutates. Make the action single-flight. Show a short result and a specific recovery action for partial failure, with no raw service output or personal paths.
- **Open Dashtouch at login** is independent and off by default. Explain why it is not available on the unsigned build. Never imply the app must be open for the helper to work.
- A fifth read-only menu row summarises next-login state. It must not trigger service inspection. Keep the four existing readings intact.
- Render on, off, loaded-only, configured-only, confirmation, partial failure and the card in light and dark with synthetic data only.
