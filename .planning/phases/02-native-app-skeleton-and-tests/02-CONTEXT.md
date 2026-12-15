# Phase 2: Native app skeleton and tests

**Decision:** 2026-12-15, brief 3 authorises both Phase 2 plans. Phase 1 introduced Mac preflight, firmware checkpoint capability and local refusal reasons. Current hardware and helper deployment are unknown.

<domain>
Build a read-only macOS 15+ menu-bar companion. The only helper operation is loopback GET /api/status. Preserve the existing Python and board ownership boundaries. Use the shared spec verbatim. Build an unsigned local bundle; test offscreen with fakes. One separate read-only status parsing check is authorised if non-intrusive.
</domain>

<decisions>
- **D-01 / MENU-01:** Native accessory app, template status glyph changing shape, AppKit menu, one hosted SwiftUI card, native commands. Quit closes only the app.
- **D-02 / STAT-01:** Discover the published token-free IPv4 loopback port safely. Show helper, device, sensor and typing status independently. `gate` means checkpoint capability, not a successful authentication. No local credentials or live focus probes.
- **D-03 / STAT-02:** One observable store; launch, open, visible refresh and manual retry. Preserve last good readings and age on later failures. Handle overlapping requests and closure.
- **D-04 / PREF-01:** Single toolbar Settings window with grouped SwiftUI Forms, restored pane and same-window About. No premature write controls.
- **D-05 / TEST-01:** Deterministic isolated unit tests and light/dark evidence from synthetic renders. No signed-in GUI, hardware, live helper or Keychain. Scratch-only build products, temp directories, preferences, caches and evidence. Local commits only. No paid resources, agreements, signing or release.
</decisions>

<deferred>
SecureField and board identity, enrolment and labels, LaunchAgent control, distribution. Do not initiate these operations, change gate policy, or add a bypass.
</deferred>
