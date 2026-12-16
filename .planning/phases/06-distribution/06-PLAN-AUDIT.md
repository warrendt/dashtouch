# Phase 6 plan review · 16 December 2026

Review identified four execution gaps. These corrections are binding:

1. The coordinator runs the existing-authority release commands, not an open-ended checkpoint. No agreement acceptance or credential lookup. A missing certificate, access requirement, membership or agreement error stops the release and goes verbatim into the private handoff.
2. The approved build uses a scratch-only freezer checked against official version, distribution SHA-256 and installed wheel contents. Require its offline checks and the exact nested bundle before running Wave 2.
3. Scan both staging and a fresh extraction for checkout paths, secrets, disallowed resources, broken links and architecture. Inspect notary evidence for sensitive content and keep identities, service snapshots, logs and release artefacts outside Git. Compare real job PID/start time, agent listing and plist SHA-256 before and after. Compare remote refs and record local commits and worktree.
4. Use the baseline counts in the brief and the prior suite logs: 346 pytest, 89 XCTest. Check continued coverage including replacements of obsolete digest-pin tests. Require synthetic appearance pairs and verified hashes. A ZIP gets an execute assessment on the extracted app, not a disk-image install assessment.
