# Phase 4: Finger Enrolment and Names

Owner approval: brief 5, 15 December 2026. Plan, independently audit, then execute. Local commits only, branch `yd-esp32-s3`.

<domain>
Manage fingerprints through the existing helper API from Settings. The app never writes labels directly or opens the hardware. Tests and evidence are entirely synthetic. No live helper calls, service changes, real Keychain access, hardware, firmware edits, signed-in UI automation, signing, release or home-directory writes. Use the approved external Phase 4 scratch root.
</domain>

<decisions>
- **D-01 / FING-01:** Join labels to `slots_used`, never the reverse. Show the count in the card and list unknown versus empty accurately. Honour capacity and the helper's 1–200 slot range. Preflight the requested free slot on the same helper before committing. Enrol once after confirmation; drive the three prompts from the helper. A new matching `ENROLL_OK` and refreshed occupancy are both required. Cancel only stops local monitoring; explain possible later completion. No implicit retry.
- **D-02 / FING-02:** A confirmed name/edit action starts a transient pause. Wait for board acknowledgement before enabling the field. Refresh at most every 30 s while editing. Refuse an existing foreign pause. Validate the label, confirm the change and verify it via a new status. Every owned pause must be released on save, cancellation, failure, disconnect, sheet dismissal, navigation, close and app exit, including in-flight acquisition/renewal. Await cleanup on orderly termination with a bound. Report unconfirmed release; 90 s board expiry is a fallback, not normal cleanup.
- **D-03 / FING-03:** The existing delete endpoint is supported. Explicit destructive confirmation, Cancel as default. Validate occupancy and target immediately before sending once, verify removal from a refreshed valid index, never the label map. Explain that the helper may remove a name before sensor acknowledgement.
- **D-04:** Use the existing strict loopback discovery, ephemeral network configuration, same-origin session-token flow and typed mutations. No token in URLs, state snapshots, logs, evidence or persistent stores. No mutation from launch, opening, refresh, polling or error recovery. Lifecycle refresh/resume only derives from an explicit naming session. Serialise actions, revoke obsolete callbacks and preserve password isolation.
</decisions>

<deferred>
Login autostart changes and release. Do not restart or reload the helper. Document the limits of the existing protocol rather than changing firmware.
</deferred>
