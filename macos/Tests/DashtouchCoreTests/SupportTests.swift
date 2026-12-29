import XCTest
@testable import DashtouchCore

final class SupportTests: XCTestCase {
    @MainActor func testPassiveViewAndExplicitBoardTest() async throws {
        for code in [200, 409] {
            let client = StatusClient(readLink: { "http://127.0.0.1:4321/" }, transport: { request in
                switch request.url?.path {
                case "/api/status":
                    return (Data("""
                    {"connected":true,"sensor":"ok","paused":false,"fp_swap_reboot_required":false,
                     "board_serial":"fixture","diagnostics":true}
                    """.utf8), 200)
                case "/api/token": return (Data(#"{"token":"fixture"}"#.utf8), 200)
                case "/api/diagnostics": return (Data(#"{"pong":true,"selftest":true}"#.utf8), code)
                default: XCTFail("Unexpected support request"); throw BoardProblem.unavailable
                }
            })
            let store = StatusStore(deviceClient: client, fetch: { try await client.fetch() })
            let reading = try await client.fetch()
            store.accept(reading)
            let support = SupportView(store: store)
            XCTAssertEqual(UpdateReport(support.store.snapshot?.device.last_update_check).title, "Not checked yet")
            store.deviceBusy = true
            XCTAssertFalse(SupportView.canTest(store: store, expected: reading))
            store.deviceBusy = false
            let message = await SupportView.testBoard(store: store, expected: reading)
            XCTAssertEqual(message.contains("passed"), code == 200)
            XCTAssertFalse(store.deviceBusy)
        }
    }

    func testNativeGuidance() {
        for anchor in ["yellow", "not-connected", "no-purple", "rotate", "pairing", "autostart", "updates"] {
            let topic = HelpTopic(fix: "help-" + anchor)
            XCTAssertEqual(topic.rawValue, anchor)
            XCTAssertFalse(topic.guidance.isEmpty)
        }
        XCTAssertEqual(HelpTopic(fix: "https://example.invalid"), .overview)
    }

    func testCheckupDoesNotTrustLabelsOrClaimPairing() {
        func row(_ state: String, _ detail: String) -> CheckupRow {
            CheckupRow(DeviceHealth(id: "pairing", label: "private", state: state, detail: detail, fix: "help-pairing"))
        }
        XCTAssertEqual(row("ok", "Paired").title, "Pairing")
        XCTAssertTrue(row("ok", "Paired").detail.contains("not verified"))
        XCTAssertNotEqual(row("bad", "Key missing").detail, row("bad", "3 rejected signatures").detail)
        XCTAssertFalse(row("other", "private").detail.contains("private"))
    }

    func testActivityOnlyEmitsKnownEvents() {
        let good = DeviceEvent(t: 1, dir: "device", text: "BOOT")
        let unsafe = ["BOOT private", "EV 1 private", "AUTH private", "renamed slot 1 to 'private'"]
        let events = [good] + unsafe.map { DeviceEvent(t: 1, dir: "device", text: $0) }
            + [DeviceEvent(t: 1, dir: "private", text: "BOOT")]
        XCTAssertEqual(ActivityLine.recent(events).map(\.message), ["Board started"])
        XCTAssertEqual(ActivityLine.recent(Array(repeating: good, count: 500)).count, 50)
    }

    @MainActor func testClosingActivityCancelsPolling() async {
        var calls = 0
        await Task {
            await ActivityLine.poll(fetch: { calls += 1; return [] }, publish: { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            })
        }.value
        XCTAssertEqual(calls, 1)
    }

    func testUpdateStatesAndDestinations() {
        let project = "https://github.com/anildash/dashtouch"
        var result = DeviceUpdate(checked: true, current: "0.9", latest: "0.10", update_available: true,
                                  security: true, headline: "Security fix", url: project)
        XCTAssertEqual(UpdateReport(result).title, "Security update available")
        XCTAssertEqual(UpdateReport(result).link?.absoluteString, project)
        XCTAssertEqual(UpdateReport(result).headline, "Security fix")
        for url in ["http://github.com/anildash/dashtouch", "https://github.com@evil.invalid/", project + "/../evil", project + "?private"] {
            result.url = url
            XCTAssertNil(UpdateReport(result).link)
        }
        result.update_available = false
        XCTAssertEqual(UpdateReport(result).title, "Invalid update response")
        result.latest = result.current
        XCTAssertEqual(UpdateReport(result).title, "Helper is up to date")
        XCTAssertEqual(UpdateReport(nil).title, "Not checked yet")
        XCTAssertEqual(UpdateReport(DeviceUpdate(checked: false, error: "Couldn't reach GitHub just now.")).title, "Couldn’t reach GitHub")
        XCTAssertEqual(UpdateReport(DeviceUpdate(checked: false, error: "private")).title, "Update check failed")
    }
}
