# Phase 3: Password Storage

**Decision:** Brief 4, 2026-12-15. Authorised sequence: GSD plan → independent plan audit → implement → isolated verification. No activation or release.

<domain>
Replace the password CLI step with one native, masked, write-only action. Change only the generic-password item used by the paired helper. Do not change the macOS login password. The helper remains the only hardware owner.
</domain>

<decisions>
- **D-01 / PASS-01:** The daemon's effective serial, including its override, is the account. Expose only a non-secret `board_serial` on the existing read-only status response. Never infer it from the serial port, firmware, labels, default constant or a user-editable field. Disable on missing, stale, ambiguous, disconnected or invalid identity. Pin the displayed destination and freshly revalidate before writing; any change aborts and clears the entry.
- **D-02 / PASS-01:** Add a Password toolbar pane after Integrations. Use a private SwiftUI `SecureField`, no prefill, reveal or value-bearing preview. Confirm only the service, board and effect. Do not send the entry through a helper, CLI, request, preferences, clipboard, file, diagnostics or test output. Clear on save, cancellation, identity loss, leaving the pane and closing the retained window.
- **D-03 / PASS-02:** Update exactly `DashboardTouch` plus the confirmed account through the Security framework, creating on not-found only. No retrieval, deletion, access-control weakening, pairing or session changes. Map failures to fixed copy. One operation at a time, with cancellation and late callbacks handled. State the five-second helper cache delay. Do not silently trim or truncate an incompatible entry.
- **D-04 / PASS-02:** Use synthetic fixtures and injected mock operations exclusively. Tests never invoke a live Keychain API, service, login session, GUI or device. Unsigned build, appearance renders and a source data-flow check in private external scratch only. No credentials, account-specific identifiers, scratch paths or run reports in Git. Local commits only on `yd-esp32-s3`.
</decisions>

<deferred>
Finger management, login jobs, signed distribution, live compatibility or access prompts. No firmware or typing policy changes.
</deferred>
