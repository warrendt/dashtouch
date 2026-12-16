# Phase 5: Login Autostart

**Approved:** 2026-12-16. The roadmap calls this phase Helper at Login. Work only on `yd-esp32-s3`, starting from `d785cdc`. No push, merge or deployment.

<domain>
General Settings manages only the user's existing `com.dashtouch.helper` LaunchAgent. Current registration/running state is independent of the plist for the next login. A reachable HTTP helper might be a manual process. Keep the menu app's own startup policy separate.
</domain>

<decisions>
- **D-01 / AUTO-01:** No launch-service calls or plist writes from app launch, opening Settings, menu polling or Refresh. Show a neutral, unchecked runtime until the user chooses Check Status. A passive helper health row is only a plist-presence hint. Explicit inspection is read-only and distinguishes running, loaded but not running, not loaded and unknown. Never infer running from the plist or HTTP.
- **D-02 / AUTO-01:** Start helper at login proposes a change. Show its current and next-login effects, retain any serial-port pin, confirm once and serialise the mutation. Revalidate the preview before applying; reject drift. Always inspect both states afterwards including nonzero exits and show partial or uncertain outcomes without auto-retrying. Provide repair for mismatches.
- **D-03 / AUTO-02:** Use the existing helper install/uninstall commands and a read-only helper status command. Preserve pin on reinstallation and a disable/re-enable cycle, including after simulated login. Never remove a foreign, malformed, symlinked or changed plist. Confirm absence of the service before removing a managed plist. Do not treat permission or inspection errors as absence.
- **D-04 / AUTO-03:** The menu app is separately opt-in, off by default. For this unsigned phase show an unavailable option, isolate policy behind a fakeable interface, and defer real `SMAppService.mainApp` integration to signed Phase 6. Never use the helper switch to register the app.
- **D-05:** Fakes only, fixture HOME under approved scratch. Never run real launch-service commands, read the real plist contents or use live services. The only real-folder evidence is the explicitly requested read-only directory listing and SHA-256 before and after. No hardware, credentials, GUI, simulator, signing, paid resources or agreements. Run one build at a time, maximum two jobs. No home writes. Preserve the password audit with a narrow, fixed-argument helper bridge exception only.
</decisions>

<deferred>
Actual registration, real login testing, helper restart, distribution and notarisation. Keep evidence, paths and machine-specific metadata outside the repository.
</deferred>
