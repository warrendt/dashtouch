---
phase: 06-distribution
plan: "01"
status: complete
requirements-completed: [DIST-02]
---

# Portable helper

The arm64 console helper contains Python 3.12, its dependencies, notices, the launch template and the local web assets. Its launch job uses the installed executable plus `run`. The frozen executable supplies the file lock. Development-only firmware setup and pairing commands aren't exposed. The existing item services, board account selection and per-user data paths are unchanged.

The previous installer must remove its own job, retaining the pin. The frozen helper rejects legacy definitions rather than replacing an unverified job. Install at a consistent location before enabling startup. The full Python suite passed 363 cases. The relocated helper's `--help` and offline `self-check` passed outside the checkout. No running service or device was needed.

The build-only interpreter on the host required macOS 27, so the freezer used a standalone arm64 runtime targeting 11.0. Staging checked every native minimum against the app's macOS 15 baseline. See external `phase6/audit/portable-freezer.txt`, `phase6/logs/freeze.log` and `phase6/logs/helper-tests.txt`.
