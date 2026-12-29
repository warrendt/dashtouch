# Phase 7 · Installed app fixes

Use the 29 December owner brief, including item 4. Keep all builds, personal paths, hashes, screenshots and log excerpts in external scratch. Test against fakes, use no live credentials or GUI. Warren alone approves the switch, starts the app and validates live device changes. The separate spare upload was authorised independently; no firmware work is part of this phase.

## Contracts

- `agent-status` adds `owner` (`checkout`, `bundled`, `none`, `foreign`); `switch-agent --expect-revision` is the only checkout transition through the signed helper. Validate and compare the complete plist. Preserve the port and avoid launching checkout code. Autostart registration of the menu app is independent.
- `POST /api/identify` accepts `{action: start|cancel, id: UUID}` (202 with ok). The `identify` status field is absent on old helpers, null when idle or an object containing `id`, `state` (`waiting`, `matched`, `no_match`) and `slot` for matches. Authenticate a fresh match; never send a password. Pause suppresses sensor scans and normal last_match requires typing, so neither supports this operation alone.
- Device controls use `/api/settings` and verify readback. `idle_color` is 0–7, `idle_style` is steady or breathing; the existing R503 interface offers no independent brightness level. Include Return, pin orientation with reboot warning, checkup, local activity, explicit update check, troubleshooting and a bounded board test. Do not show untrusted log payloads or claim a configured pairing key proves a board match.
- Preserve the Dock-less `LSUIElement` host and `LSBackgroundOnly` embedded helper. Verify both in staged and installed builds. The development job launches a foreground Python app. Dock force-quit and launchd KeepAlive explain the observed repeated starts; there is no evidence of a crash loop.
