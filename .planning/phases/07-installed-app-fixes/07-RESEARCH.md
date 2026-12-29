# Phase 7 findings

## Startup

The old menu app asked `HelperTrust` to validate the host once at construction. Any failure permanently removed the login adapter. The same “Login Items unavailable” message also represented `SMAppService.mainApp.status == .notFound` and unknown future statuses. The old UI cannot distinguish these causes. Strict signature validation, the exact Developer ID requirement and installed file permissions passed. The successful inspection of the running helper proves host validation worked at inspection time. No historic log identifies the earlier branch. Revalidate at each explicit check and change, distinguish outcomes and leave registration opt-in. See [Apple’s registration states](https://developer.apple.com/documentation/servicemanagement/smappservice/status-swift.enum).

The checked-out job has a different executable, arguments and working directory from the frozen helper. Comparing its plist only to a frozen job gives `next_login: unknown`. Recognise the complete checkout template and cross-check the actual loaded job. Require a reviewed revision and preserve the pin. The signed helper must perform the switch itself without executing a program named by the old plist.

## Dock

LaunchServices classified the Homebrew framework interpreter as a foreground Python application. Dock logs record a force-quit; the launchd job has KeepAlive, a 10-second minimum runtime, three starts and a last termination by signal 15. The two restarts were minutes apart and stderr was empty. This supports relaunch after termination; there is no evidence of a crash loop. Keep the shipped background helper’s direct executable invocation, LSBackgroundOnly, and the menu app’s LSUIElement and accessory activation policy.

## Fingers and device

Firmware `PAUSE` stops scans. `last_match` is populated after sending a typing reply. An identification session must intercept verified events first and answer `STOP`. Give it a bounded deadline, unique session ID, a cleanup path and tests for events crossing session boundaries. A local key alone cannot prove that a newly connected board shares it.

The web UI and firmware expose seven idle colours, Off, two idle styles and automatic Return. There is no independent brightness control. The helper also exposes sensor pin orientation. `PING` and `SELFTEST` can run through the existing serial owner; the firmware test uses fixed vectors and cannot attest a pairing. Confirm setting changes through fresh status. Preserve the helper’s explicit network opt-in for upstream update checks.
