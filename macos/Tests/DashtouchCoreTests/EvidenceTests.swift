import AppKit
import XCTest
@testable import DashtouchCore

final class EvidenceTests: XCTestCase {
    @MainActor func testFullDestinationAndConfirmationAppearances() async throws {
        let serial = String(repeating: "Test-123", count: 8)
        let board = try XCTUnwrap(BoardAccount(serial))
        let model = PasswordFixture.model(board: board)
        model.activate()
        await model.work?.value
        let pane = SettingsPane.password
        let form = SettingsContent(pane: pane, store: StatusStore(fetch: { throw CancellationError() }),
                                   version: .current, password: model)
        try Offscreen.capture(form, name: "password-long-board", width: UI.settingsWidth, height: pane.height)
        model.deactivate()

        let review = PasswordFixture.model(board: board)
        review.activate()
        await review.work?.value
        PasswordFixture.enter(review)
        review.review()
        let target = try XCTUnwrap(review.confirmation)
        XCTAssertTrue(target.serial == serial)
        let sheet = PasswordConfirmation(account: target, cancel: review.cancel, confirm: review.confirm)
        try Offscreen.capture(sheet, name: "password-confirmation", width: UI.settingsWidth - UI.xxl * 2)
        sheet.cancel()
        XCTAssertTrue(review.isEmpty && review.confirmation == nil && review.result == .cancelled)
        review.deactivate()
    }

    @MainActor func testPasswordAppearances() async throws {
        let store = StatusStore(fetch: { throw CancellationError() })
        let version = AppVersion(version: "0.1.0", build: "1")
        let pane = SettingsPane.password
        func capture(_ model: PasswordModel, _ state: String) throws {
            let form = SettingsContent(pane: pane, store: store, version: version, password: model)
            try Offscreen.capture(form, name: "password-\(state)", width: UI.settingsWidth, height: pane.height)
        }

        let blocked = PasswordModel(resolve: { _ in .failure(.ambiguous) }, writer: RecordingWriter(), refresh: {})
        blocked.activate()
        await blocked.work?.value
        XCTAssertFalse(blocked.canEdit)
        try capture(blocked, "identity-blocked")
        blocked.deactivate()

        let editing = PasswordFixture.model()
        editing.activate()
        await editing.work?.value
        XCTAssertTrue(editing.isEmpty && editing.canEdit)
        try capture(editing, "empty")
        PasswordFixture.enter(editing)
        XCTAssertTrue(editing.canReview)
        try capture(editing, "ready")
        editing.deactivate()

        // Drive confirmation on the model before attaching an offscreen host.
        // A test must never present a system sheet on the desktop.
        let paused = RecordingWriter(suspend: true)
        let model = PasswordModel(resolve: { _ in .success(PasswordFixture.board) }, writer: paused, refresh: {})
        model.activate()
        await model.work?.value
        PasswordFixture.enter(model)
        model.review()
        XCTAssertTrue(model.confirmation == PasswordFixture.board)
        model.confirm()
        try await paused.waitForDispatch()
        XCTAssertTrue(model.saving && model.isEmpty)
        try capture(model, "saving")
        await paused.release()
        await model.work?.value
        XCTAssertEqual(model.result, .saved)
        try capture(model, "saved")
        model.deactivate()

        for (state, outcome) in [("denied", WriteOutcome.denied), ("error", .failed)] {
            let fixture = PasswordFixture.model(outcome)
            fixture.activate()
            await fixture.work?.value
            PasswordFixture.enter(fixture)
            fixture.review()
            fixture.confirm()
            await fixture.work?.value
            XCTAssertTrue(fixture.isEmpty && fixture.result == outcome)
            try capture(fixture, state)
            fixture.deactivate()
        }
    }

    @MainActor func testSettingsAppearances() async throws {
        let store = StatusStore(fetch: { Fixtures.snapshot() }, now: { Fixtures.time })
        store.refresh()
        await store.request?.value
        for pane in SettingsPane.allCases where pane != .password {
            let view = SettingsContent(pane: pane, store: store, version: .init(version: "0.1.0", build: "1"),
                                       password: PasswordFixture.model())
            try Offscreen.capture(view, name: "settings-\(pane.rawValue.lowercased())",
                                  width: UI.settingsWidth, height: pane.height)
        }
    }

    @MainActor func testStatusCardAppearances() async throws {
        let normal = Fixtures.snapshot()
        let cases: [(String, CardReading)] = [
            ("checking", .checking),
            ("fresh", Fixtures.card(normal)),
            ("refreshing", Fixtures.card(normal, refreshing: true)),
            ("disconnected", Fixtures.card(Fixtures.snapshot(connected: false))),
            ("ambiguous", Fixtures.card(Fixtures.snapshot(connected: false, ambiguous: true))),
            ("unknown", Fixtures.card(Fixtures.snapshot(sensor: "unknown", health: nil))),
            ("fault", Fixtures.card(Fixtures.snapshot(sensor: "fail", health: "bad"))),
            ("reboot", Fixtures.card(Fixtures.snapshot(reboot: true))),
            ("paused", Fixtures.card(Fixtures.snapshot(paused: true))),
            ("denied", Fixtures.card(Fixtures.snapshot(denial: "unsupported_focus"))),
            ("legacy", Fixtures.card(Fixtures.snapshot(gate: false))),
            ("unavailable", Fixtures.card(nil, failed: true)),
            ("stale", Fixtures.card(normal, failed: true)),
        ]
        for (name, reading) in cases {
            try Offscreen.capture(StatusCard(reading: reading, copy: { _ in XCTFail() }),
                                  name: "status-\(name)", width: UI.cardWidth)
        }
    }
}
