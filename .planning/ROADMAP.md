# Roadmap: Dashtouch for macOS

## Overview

The [Safety Gate decision](phases/01-safety-gate/01-CONTEXT.md) takes priority over the native app. The [helper and firmware review](research/SUMMARY.md) identifies one reliable intervention: withhold the password reply before sending it. Once the board accepts a reply, the Mac cannot bind its USB keyboard output to a field or recall it if focus moves.

**Decision before adoption:** The proposed gate disables previously working fingerprint-triggered password typing, even at legitimate prompts. Warren must explicitly accept that loss or hold rollout. Secure input and foreground identity alone never authorise production typing. Saving a password later does not enable it.

## Phases

- [ ] **Phase 1: Safety Gate** - Refuse unsafe matches in the helper, even without the app.
- [ ] **Phase 2: Native App Skeleton and Tests** - Check device and sensor status from the menu and open Settings.
- [ ] **Phase 3: Password Storage** - Update only the confirmed board's Keychain item.
- [ ] **Phase 4: Finger Enrolment and Names** - Enrol a free slot and name occupied slots through the helper.
- [ ] **Phase 5: Helper at Login** - Control startup and distinguish it from current registration.
- [ ] **Phase 6: Distribution** - Verify the signed, notarised app and its installation in isolation.

## Phase Details

Acceptance criteria describe future checks, not results. Follow [project constraints](PROJECT.md): synthetic inputs, mocks and isolated storage only. Keep temporary files, builds, test output and screenshots in the brief's external scratch folder. No home writes, real secrets, signed-in GUI automation, paid resources or Apple agreements. For changes in Phases 3–5, preview scope without secrets, confirm once, run one operation at a time, report the result and refresh ([design spec §9](../docs/design/MACOS-UI-SPEC.md)).

### Phase 1: Safety Gate
**Goal**: A fingerprint match cannot trigger an unbound password reply, including at startup or after reconnect with no app running.
**Depends on**: Nothing
**Requirements**: SAFE-01, SAFE-02, SAFE-03, SAFE-04
**Success Criteria** (what must be TRUE):
  1. Fake cases show refusal unless secure event input is active and the foreground system authentication context is verified in the active session. Ordinary apps, ambiguous Terminal prompts, stale or missing evidence, errors and focus changes all deny.
  2. Even favourable snapshots for loginwindow, SecurityAgent, lock or screensaver, and verified local sudo in a secure terminal yield no encrypted password reply and no password serial output on current HID. There is no retry, queued release or override.
  3. Users see a local refusal, not a delivery success. A denied valid event consumes its counter once. No credential, field content or raw event appears in output.
  4. Repeatable fake clock, focus and transport tests distinguish pre-send silence from simulated focus loss after handoff. Authentication, replay rejection, reconnects and unrelated commands retain their expected behaviour.
  5. The adoption decision states which typing workflows stop working and why a successful pre-send check cannot guarantee delivery. Rollout stays blocked pending explicit review.
**Plans**: 2 sequential plans, 6 tasks. Planning only; no execution authorised.

- [ ] Wave 1 · [01-01](phases/01-safety-gate/01-01-PLAN.md) — Refuse before encryption, assess macOS signals and keep the local refusal visible through timeout.
- [ ] Wave 2 · [01-02](phases/01-safety-gate/01-02-PLAN.md) — After 01-01, check status and history with fakes, demonstrate the focus race and stop for an adoption decision.

### Phase 2: Native App Skeleton and Tests
**Goal**: Users can distinguish an unavailable helper, disconnected board and sensor problem from a read-only native menu and reach one Settings window. See the [native skeleton handoff and test matrix](research/NATIVE-SKELETON.md).
**Depends on**: Phase 1
**Requirements**: MENU-01, STAT-01, STAT-02, PREF-01, TEST-01
**Success Criteria** (what must be TRUE):
  1. On macOS 15+, the accessory app has no Dock icon. An 18 pt template icon changes shape with state. Its native AppKit menu places one SwiftUI card above Refresh (⌘R), Settings… (⌘,), About Dashtouch and Quit Dashtouch (⌘Q). Quitting leaves the helper running.
  2. The card shows separate Device and Sensor rows with text and symbols from token-free loopback `GET /api/status`, including alternate ports. A disconnected board never shows a cached healthy sensor as current. Unknown and pending power-cycle readings remain distinct from failure.
  3. The open card updates in place from checking to fresh. A failed fetch shows unavailable if no data exists, otherwise stale readings with the local last-success time. Refresh recovers without discarding good data.
  4. Settings opens or refocuses one 540 pt window with grouped Forms and toolbar panes General, Integrations, Advanced and About. The title follows the pane, selection survives reopening and About selects that pane in the same window.
  5. Deterministic unit tests cover loopback selection, redirect refusal, transport and decoding errors, freshness transitions, menu order and actions, and Settings routing without hardware, a live helper, Keychain or personal preferences. Isolated light/dark screenshots show the menu and panes against design spec §§3–4.
**Plans**: TBD
**UI hint**: yes

### Phase 3: Password Storage
**Goal**: Users can update the helper's stored password in Settings without changing their Mac account password.
**Depends on**: Phase 2
**Requirements**: PASS-01, PASS-02
**Success Criteria** (what must be TRUE):
  1. Users confirm a masked SwiftUI `SecureField` entry for the effective board serial, including an override. Missing or ambiguous identity blocks saving; status alone cannot establish the account.
  2. Fake create and update checks show a direct write only to the `DashboardTouch` generic-password item for that serial. No prefill, logs, printed output, arguments, network requests or files disclose the entry.
  3. Users can distinguish saved, cancelled, denied and failed outcomes. Other items remain untouched. Fake helper reads verify compatibility across the five-second cache delay, whitespace handling and access failures without claiming login success.
**Plans**: TBD
**UI hint**: yes

### Phase 4: Finger Enrolment and Names
**Goal**: Users can enrol and identify fingers in Settings without editing label files.
**Depends on**: Phase 2
**Requirements**: FING-01, FING-02
**Success Criteria** (what must be TRUE):
  1. Users can choose a free slot and follow first touch, lift and second touch. Completion requires helper confirmation and refreshed occupancy of that slot, not just a queued request.
  2. Full capacity, failure, interruption and timeout each show a recovery action without claiming success or silently repeating the request.
  3. Users see named and unnamed occupied slots, can assign or rename through the helper and see the refreshed name. Matching pauses during editing and resumes on exit, including cancellation or focus loss.
**Plans**: TBD
**UI hint**: yes

### Phase 5: Helper at Login
**Goal**: Users can control whether `com.dashtouch.helper` starts at login from General Settings.
**Depends on**: Phase 2
**Requirements**: AUTO-01
**Success Criteria** (what must be TRUE):
  1. Users see current registration and next-login configuration separately, including when a plist exists without a registered job.
  2. Enabling and disabling survive simulated login and preserve any serial-port pin. Partial changes show the actual state and a recovery action.
**Plans**: TBD
**UI hint**: yes

### Phase 6: Distribution
**Goal**: Users receive a verifiable Developer ID signed and notarised app only after the safety decision and release checks pass.
**Depends on**: Phase 3, Phase 4, Phase 5
**Requirements**: DIST-01
**Success Criteria** (what must be TRUE):
  1. A reviewer can verify the distributed build's Developer ID signature and notarisation against evidence for that same build.
  2. Isolated installation and launch checks pass for that build. Missing evidence, unavailable signing prerequisites or an unresolved typing-loss decision block release; no heuristic typing fallback ships.
**Plans**: TBD

## Progress

Planned order: 1 → 2 → 3 → 4 → 5 → 6. Phases 3–5 each use the same Settings shell.

| Phase | Plans Complete | Status | Completed |
|-------|----------------|--------|-----------|
| 1. Safety Gate | 0/2 | Planned, on hold | - |
| 2. Native App Skeleton and Tests | 0/TBD | Not started | - |
| 3. Password Storage | 0/TBD | Not started | - |
| 4. Finger Enrolment and Names | 0/TBD | Not started | - |
| 5. Helper at Login | 0/TBD | Not started | - |
| 6. Distribution | 0/TBD | Not started | - |
