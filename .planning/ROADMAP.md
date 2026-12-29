# Roadmap: Dashtouch for macOS

## Overview

The [owner decision](phases/01-safety-gate/01-CONTEXT.md) keeps fingerprint unlock. Require secure input and a recognised foreground process, then recheck before small chunks on updated firmware. The [helper and firmware review](research/SUMMARY.md) explains why this lowers rather than eliminates wrong-field risk.

## Phases

- [x] **Phase 1: Safety Gate** - Guard matches in the helper and recheck before each output step. [Verified in isolation](phases/01-safety-gate/01-VERIFICATION.md), 2026-12-15.
- [x] **Phase 2: Native App Skeleton and Tests** - Check device and sensor status from the menu and open Settings. [Verified offscreen](phases/02-native-app-skeleton-and-tests/02-VERIFICATION.md), 2026-12-15.
- [x] **Phase 3: Password Storage** - Update only the confirmed board's Keychain item. [Verified with mocks](phases/03-password-storage/03-VERIFICATION.md), 2026-12-15.
- [x] **Phase 4: Finger Enrolment and Names** - Enrol, name and delete through the helper. [Verified with fakes](phases/04-finger-enrolment-and-names/04-VERIFICATION.md), 2026-12-15.
- [x] **Phase 5: Helper at Login** - Control startup and distinguish it from current registration. [Verified with fakes](phases/05-helper-at-login/05-VERIFICATION.md), 2026-12-16.
- [x] **Phase 6: Distribution** - Verify the signed, notarised app and its installation in isolation. [Verified from the final ZIP](phases/06-distribution/06-VERIFICATION.md), 2026-12-16.
- [x] **Phase 7: Installed app fixes** - Switch the checkout helper, identify fingers without typing, restore device controls and install 0.1.1. [Offline verification and owner checks](phases/07-installed-app-fixes/07-VERIFICATION.md).

## Phase Details

Acceptance criteria describe future checks, not results. Follow [project constraints](PROJECT.md): synthetic inputs, mocks and isolated storage only. Keep temporary files, builds, test output and screenshots in the brief's external scratch folder. No home writes, real secrets, signed-in GUI automation, paid resources or Apple agreements. For changes in Phases 3–5, preview scope without secrets, confirm once, run one operation at a time, report the result and refresh ([design spec §9](../docs/design/MACOS-UI-SPEC.md)).

### Phase 1: Safety Gate
**Goal**: Guard fingerprint unlock independently of the menu app and stop further output when the observed authentication context changes.
**Depends on**: Nothing
**Requirements**: SAFE-01, SAFE-02, SAFE-03, SAFE-04
**Success Criteria** (what must be TRUE):
  1. Fakes distinguish approved authentication surfaces from ordinary apps, absent secure input and missing or changing evidence.
  2. Updated firmware needs a fresh check before each chunk and Return. Focus change, PAUSE or lost authorisation aborts the remaining output.
  3. A denied match consumes its counter. Status and logs explain the refusal without secrets or a misleading success.
  4. Isolated tests and a compile-only ESP32-S3 build use synthetic data. The security note covers residual risk, old firmware and terminal ambiguity.
**Plans**: 2 plans sharing one wire contract, helper and firmware in parallel.

- [x] [01-01](phases/01-safety-gate/01-01-PLAN.md) — Mac gate, refusal reporting and checkpoint handling.
- [x] [01-02](phases/01-safety-gate/01-02-PLAN.md) — Board checkpoints and abort handling; compile only.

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
**Plans**: Two sequential plans, six tasks complete.

- [x] Wave 1 · [02-01](phases/02-native-app-skeleton-and-tests/02-01-PLAN.md) — Native accessory, status menu, read-only loopback client, simulated readings and refresh lifecycle.
- [x] Wave 2 · [02-02](phases/02-native-app-skeleton-and-tests/02-02-PLAN.md) — Toolbar Settings and About, isolated tests, offscreen light/dark evidence and local app assembly.

**UI hint**: yes

### Phase 3: Password Storage
**Goal**: Users can update the helper's stored password in Settings without changing their Mac account password.
**Depends on**: Phase 2
**Requirements**: PASS-01, PASS-02
**Success Criteria** (what must be TRUE):
  1. Users confirm a masked SwiftUI `SecureField` entry for the effective board serial, including an override. Missing or ambiguous identity blocks saving. Revalidate the helper's new `board_serial` before the write.
  2. Fake create and update checks show a direct write only to the `DashboardTouch` generic-password item for that serial. No prefill, logs, printed output, arguments, network requests or files disclose the entry.
  3. Users can distinguish saved, cancelled, denied and failed outcomes. Other items remain untouched. Fake helper reads verify compatibility across the five-second cache delay, whitespace handling and access failures without claiming login success.
**Plans**: Two sequential plans complete after [independent plan audit](phases/03-password-storage/03-PLAN-AUDIT.md).

- [x] [03-01](phases/03-password-storage/03-01-PLAN.md) — Read-only identity, fresh validation and write-only Keychain adapter with mock coverage.
- [x] [03-02](phases/03-password-storage/03-02-PLAN.md) — Confirmation, lifecycle, native Password pane, renders and data-flow checks.

**UI hint**: yes

### Phase 4: Finger Enrolment and Names
**Goal**: Users can enrol and identify fingers in Settings without editing label files.
**Depends on**: Phase 2
**Requirements**: FING-01, FING-02, FING-03
**Success Criteria** (what must be TRUE):
  1. Users see the enrolled count and can enrol into a free slot, following first touch, lift and second touch. Completion requires matching helper confirmation and refreshed occupancy of that slot, not just a queued request.
  2. Full capacity, failure, interruption and timeout each show a recovery action without claiming success or silently repeating the request.
  3. Users see named and unnamed occupied slots, can assign or rename through the helper and see the refreshed name. Matching pauses during editing and resumes on exit, including cancellation or focus loss.
  4. Users must confirm deletion. A missing label is insufficient: only a refreshed index without the slot establishes removal.
**Plans**: Two sequential plans completed after [independent audit](phases/04-finger-enrolment-and-names/04-PLAN-AUDIT.md).

- [x] [04-01](phases/04-finger-enrolment-and-names/04-01-PLAN.md) — Slot inventory, helper contract and operation lifecycle with fake verification.
- [x] [04-02](phases/04-finger-enrolment-and-names/04-02-PLAN.md) — Native Fingers settings, lifecycle cleanup, card count and offscreen verification.
**UI hint**: yes

### Phase 5: Helper at Login
**Goal**: Users can control whether `com.dashtouch.helper` starts at login from General Settings.
**Depends on**: Phase 2
**Requirements**: AUTO-01, AUTO-02, AUTO-03
**Success Criteria** (what must be TRUE):
  1. Users see current registration and next-login configuration separately, including when a plist exists without a registered job.
  2. Enabling and disabling survive simulated login and preserve any serial-port pin. Partial changes show the actual state and a recovery action.
  3. Passive paths use no launch services. Only a reviewed and confirmed change updates the job. Uninstall removes the managed plist safely.
  4. Menu-app startup is separate, off by default and unavailable for registration in the unsigned build.
**Plans**: Two waves complete after [independent audit](phases/05-helper-at-login/05-PLAN-AUDIT.md).

- [x] [05-01](phases/05-helper-at-login/05-01-PLAN.md) — Helper status, safe removal, port preservation and simulated login.
- [x] [05-02](phases/05-helper-at-login/05-02-PLAN.md) — Native startup controls, preview and verification, menu row and unsigned evidence.
**UI hint**: yes

### Phase 6: Distribution
**Goal**: Users receive a verifiable Developer ID signed and notarised app only after the safety decision and release checks pass.
**Depends on**: Phase 3, Phase 4, Phase 5
**Requirements**: DIST-01, DIST-02, DIST-03
**Success Criteria** (what must be TRUE):
  1. A reviewer can verify the distributed build's Developer ID signature and notarisation against evidence for that same build.
  2. The final ZIP verifies after extraction into scratch without relying on checkout paths or the developer's environment. No desktop launch; interactive installation checks are reserved for the owner.
  3. A fixed, same-team nested helper and the independent opt-in app login item preserve earlier behaviour. Any signing, agreement or account blocker stops release.
**Plans**: Two parallel implementation tracks, followed by a single release gate.

- [x] [06-01](phases/06-distribution/06-01-PLAN.md) — Frozen helper and portable agent contract.
- [x] [06-02](phases/06-distribution/06-02-PLAN.md) — Verify the embedded helper and implement opt-in app login.
- [x] [06-03](phases/06-distribution/06-03-PLAN.md) — Assemble, sign, notarise, staple and assess the archive.

### Phase 7: Installed app fixes
**Goal**: Warren can inspect and switch the running helper, identify a finger safely and manage the sensor from the signed menu app.
**Depends on**: Phase 6
**Requirements**: START-07, IDENTIFY-07, DEVICE-07, DIST-07
**Success Criteria**:
  1. Distinguish checkout, bundled and foreign jobs. A single confirmation switches a recognised job, preserves its pin and verifies ownership and startup. Keep the menu and bundled helper out of the Dock.
  2. A fresh authenticated match identifies a slot without password output. Cancellation, timeouts and old helpers fail safely.
  3. Native ring controls, device settings, diagnostics, help, updates and activity use the existing loopback service. Document actual hardware limits.
  4. Isolated suites and paired appearance captures pass before signing, notarisation, stapling, installation and offline verification. Leave migration, opening the new app and hardware validation to Warren.

## Progress

Planned order: 1 → 2 → 3 → 4 → 5 → 6. Phases 3–5 each use the same Settings shell.

| Phase | Plans Complete | Status | Completed |
|-------|----------------|--------|-----------|
| 1. Safety Gate | 2/2 | Complete, no flash | 2026-12-15 |
| 2. Native App Skeleton and Tests | 2/2 | Complete, unsigned | 2026-12-15 |
| 3. Password Storage | 2/2 | Complete, mock verified | 2026-12-15 |
| 4. Finger Enrolment and Names | 2/2 | Complete, fake verified | 2026-12-15 |
| 5. Helper at Login | 2/2 | Complete, fake verified | 2026-12-16 |
| 6. Distribution | 3/3 | Complete, local ZIP verified | 2026-12-16 |
| 7. Installed app fixes | 6/6 | Installed, owner interaction pending | 2026-12-29 |
