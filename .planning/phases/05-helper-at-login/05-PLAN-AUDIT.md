# Pre-build review · Login Autostart

The independent plan checker reviewed `d13791c` on 2026-12-16. Both plans cover AUTO-01–03; no blocker. The following clarifications bind execution:

- Keep only the serial-port pin in a private helper-owned `~/.dashtouch/agent-port` file when disabling. Only an explicit confirmed operation may write. The entire home, including this path, must be redirected to a scratch fixture in tests. Never use or inspect the actual user configuration in a test.
- Divide 05-02 into independent bridge, model and presentation changes. Use one Swift build at a time, at most two jobs. The local unsigned bundle may contain a checkout-specific helper locator; never commit generated machine paths or use a plist-supplied executable. No live menu-app registration.
- Require a named passive test for launch, General, menu polling, Refresh and cancellation. Require zero process/service calls and zero writes until explicit inspection or confirmation as appropriate. Verify that real-agent listing and target checksum match before and after; the coordinator holds this private evidence and compares the remote refs and worktree after local commits.
- Confirm the previous run counts and manifest independently. A valid current suite must have at least 74 Swift and 272 helper cases and at least 78 prior PNGs plus all new views.
- A filesystem recheck cannot guard all outside changes after the check. Serialise cooperating callers, refuse drift and preserve an unexpected replacement. File presence alone does not prove registration or next-login policy approval.
