# Phase 4: Finger enrolment and names - Research

**Researched:** 2026-12-15 (local sources only; Context7 quota exhausted)
**Confidence:** HIGH for wire facts read this session; MEDIUM for timing.

## User Constraints
Brief: helper is sole label writer; fakes only; no mutating calls to live helper; no helper/firmware change; pause released on every exit; delete only if already supported; report enrol success only after `ENROLL_OK n` AND refreshed `slots_used`.

## Wire data [VERIFIED: helper/dashtouch_helper/webui.py:214-222]
- `GET /api/status` (no token, Host must be `127.0.0.1:<port>`/`localhost:<port>`): daemon state plus `slots` = labels map `{"<slot>": {"label": str, "added": float}}`, `health`, `board_serial`.
- State keys [VERIFIED: helper/dashtouch_helper/daemon.py:66-67]: `enroll_stage`, `cap` (string), `slots_used` (sorted ints 1..200), `event_seq`, `paused`.
- Unnamed = slot in `slots_used` with no `slots` entry (or empty label). Orphan labels are pruned on `INDEX_OK` (daemon.py:333-339); join from `slots_used`, never the other way.
- Token: `GET /api/token` -> `{"token"}`; POSTs need header `X-DT-Token` (webui.py:230-245). Fetch per session, keep in memory only.

## Routes (all POST, 202 `{"ok":true}` = queued only) [VERIFIED: webui.py:267-370]
| Route | Body | Notes |
|---|---|---|
| `/api/enroll` | `{slot,label}` | slot 1..200 else 400; stores `pending_label`, clears `enroll_stage`, sends `ENROLL n` |
| `/api/label` | `{slot,label}` | label truncated to 64; saved immediately, no device check; 202 even for unused slot |
| `/api/delete` | `{slot}` | pops label first, then `DELETE n` |
| `/api/pause` | `{paused: bool}` | non-bool -> 400; sends `PAUSE 1/0` |
Errors: 403 bad host/token, 400 bad request.

## Success semantics and limits
- 202 never means success. Enrol: `enroll_stage` walks `ENROLL_WAIT_FINGER_1`, `ENROLL_REMOVE_FINGER`, `ENROLL_WAIT_FINGER_2`, then `ENROLL_OK <n>` or `ENROLL_FAIL` (payload stripped) (daemon.py:229-243; docs/protocol.md:50).
- `ENROLL_OK` triggers helper `INDEX`; `slots_used` refreshes later. App must poll `/api/status` until slot appears in `slots_used`; before that show "confirming".
- Stage is cleared to "" by TOUCH/NO_MATCH/any ENROLL_ line then set again (daemon.py:241-243, 275); only `event_seq` increments reliably. Terminal stages persist until the next event; a stale `ENROLL_OK`/`ENROLL_FAIL` from a prior run may still be in state when starting. Mitigation: record `event_seq` before POST and require a stage observed after POST with `ENROLL_OK <requested slot>`; ignore other slot numbers.
- Blank label on enrol leaves slot unnamed; name afterwards via `/api/label` (daemon.py:279-293).
- Delete: `DELETE_OK n` triggers INDEX; `DELETE_FAIL n` leaves `slots_used`. Helper removes the label BEFORE the device confirms, so a failed delete loses the name (known limitation, report it; no helper change). Confirm gone only from refreshed `slots_used`. Supported today, so include with destructive confirmation.
- No cancel route and no timeout in the helper. Cancel/timeout are app-side only: stop polling, show "may still be running on the board", never resend `ENROLL`. Disconnect (status unreachable) -> unknown outcome, re-read status before any claim.
- Capacity: `cap` is a string from `STATUS_OK` (daemon.py:308); empty until known. Pick the lowest unused slot in 1…min(cap, 200). Unlike the web page's display fallback, block enrolment for an unknown or invalid capacity. The helper does not reject an occupied slot on `/api/enroll`; preflight it again after confirmation.

## Pause [VERIFIED: docs/protocol.md:94-117]
Firmware auto-resumes after 90 s without `PAUSE 1`; the existing web UI refreshes every 30 s while a name field is open (`helper/web/app.js:635–658`). Wait for `paused` before revealing an editable field, renew only the owned pause and release after any attempted acquisition. If pause is lost, stop editing and clean up; never silently reacquire. Release is best-effort on transport loss. Enrolment itself does not acquire a pause.

## Architecture
Reuse phase 2/3 helper client; add `SlotStore` (join status), `EnrolmentMachine` (pure reducer over snapshots + clock), `PauseLease` (refresh timer, idempotent release). Views: slot list, step panel, rename sheet, delete alert; status card shows `slots_used.count`.

## Don't hand-roll
No direct labels file writes; no retry of POSTs; no token persistence.

## Pitfalls
Stale terminal stage; polling lag between OK and `slots_used`; list drift while another client edits; double-submit of Enrol; pause leak on crash (90 s net); label of 64 chars max (trim in UI).

## Validation Architecture
- Framework: XCTest/Swift Testing per existing package; helper suite unchanged (no helper edits).
- Fake HTTP: injectable transport protocol returning scripted `/api/status` snapshots (stages, `slots_used`, `cap`, `event_seq`) and recording POSTs (path, body, token header). Fake clock for timeouts and 30 s refresh.
- Machine tests: happy path 3 stages + OK + slots_used lag; FAIL; timeout; capacity full; cancel (no further POST); disconnect; stale OK ignored; wrong-slot OK ignored.
- Rename: pause POST true on open, refresh at 30 s, false on save, cancel, close, quit, and error; exactly one `/api/label`.
- Delete: confirmation required; no POST before confirm; gone only after refreshed list; DELETE_FAIL keeps slot.
- No-mutation audit: fake records zero POSTs on launch/refresh/list view; every POST tied to a user action in the test.
- Offscreen renders per brief with synthetic data; commands: `swift test`, helper suite.

## Assumptions
The helper has no operation ID, atomic free-slot reservation or pause owner. A competing client can still race a valid preflight. Distinguish a local cancel from an actual sensor cancellation. Do not infer a detailed failure cause from the stripped ENROLL_FAIL stage.
