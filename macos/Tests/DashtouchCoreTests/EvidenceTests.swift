import AppKit
import XCTest
@testable import DashtouchCore

final class EvidenceTests: XCTestCase {
    @MainActor func testCheckoutSwitchAppearances() async throws {
        let agent = FakeAgent(.running, .on, pinned: true, owner: .checkout)
        let startup = AutostartModel(service: agent, application: FakeMenuLogin())
        let store = StatusStore(startup: startup, fetch: { Fixtures.snapshot() }, now: { Fixtures.time })
        store.accept(FingerHarness.status([1, 2]))
        startup.check()
        await startup.work?.value
        XCTAssertTrue(startup.canSwitch)
        for name in ["checkout", "switched"] {
            if name == "switched" {
                startup.reviewSwitch()
                XCTAssertNotNil(startup.preview)
                startup.confirm()
                await startup.work?.value
                await store.request?.value
                XCTAssertEqual(startup.result, .switched)
                XCTAssertFalse(startup.canSwitch)
            }
            let view = SettingsContent(pane: .general, store: store, version: .current,
                                       password: PasswordFixture.model(), fingers: FingerHarness.inert(store))
            try Offscreen.capture(view, name: "startup-\(name)", width: UI.settingsWidth,
                                  height: SettingsPane.general.height)
        }
        XCTAssertEqual(agent.fileWrites, 1)
    }

    @MainActor func testNativeDeviceAndSupportAppearances() async throws {
        let client = StatusClient(readLink: { nil }, transport: { _ in XCTFail(); throw CancellationError() })
        let store = StatusStore(deviceClient: client, fetch: { throw CancellationError() }, now: { Fixtures.time })
        var snapshot = FingerHarness.status([1, 2], labels: [1: "Right thumb", 2: "Left index"])
        snapshot.originPort = 3274
        snapshot.device = DeviceDetails(
            settings: .init(idle_color: 3, idle_style: 2, press_enter: true, fp_swap: false),
            fw: "0.1.0", health: [
                .init(id: "device", label: "Device", state: "ok", detail: "Connected", fix: "help-not-connected"),
                .init(id: "sensor", label: "Sensor", state: "ok", detail: "Responding", fix: "help-no-purple"),
                .init(id: "password", label: "Password", state: "ok", detail: "In your Keychain", fix: "help-rotate"),
                .init(id: "pairing", label: "Pairing", state: "ok", detail: "Key configured", fix: "help-pairing"),
                .init(id: "autostart", label: "Autostart", state: "ok", detail: "Plist present", fix: "help-autostart")
            ], diagnostics: true)
        store.accept(snapshot)
        for (pane, name) in [(SettingsPane.device, "ring"), (.advanced, "support")] {
            let view = SettingsContent(pane: pane, store: store, version: .current,
                                       password: PasswordFixture.model(), fingers: FingerHarness.inert(store))
            try Offscreen.capture(view, name: name, width: UI.settingsWidth, height: pane.height)
        }
    }

    @MainActor func testOptInMenuLoginAppearances() async throws {
        let general = SettingsPane.general
        for (suffix, state) in [("unchecked", AppLoginState.unchecked), ("off", .off), ("on", .on),
                                ("approval", .approval), ("unavailable", .unavailable), ("missing", .notFound)] {
            let item = FakeMenuLogin()
            item.observed = state == .unchecked ? .off : state
            let startup = AutostartModel(service: FakeAgent(.running, .on), application: item)
            let store = StatusStore(startup: startup, fetch: { throw CancellationError() })
            if state != .unchecked { startup.check(); await startup.work?.value }
            XCTAssertEqual(startup.appState, state)
            let view = SettingsContent(pane: general, store: store, version: .current,
                                       password: PasswordFixture.model(), fingers: FingerHarness.inert(store))
            try Offscreen.capture(view, name: "app-login-\(suffix)", width: UI.settingsWidth, height: general.height)
            XCTAssertEqual(item.mutations, 0)
        }
        let model = AutostartModel(application: FakeMenuLogin())
        model.check()
        model.reviewApplication(enable: true)
        let sheet = StartupConfirmation(change: try XCTUnwrap(model.preview), cancel: model.dismiss,
                                        confirm: model.confirm)
        try Offscreen.capture(sheet, name: "app-login-confirmation", width: UI.fingerSheetWidth)
        sheet.cancel()
    }

    @MainActor func testStartupAppearancesAndMenu() async throws {
        let general = SettingsPane.general
        let cases: [(String, HelperRuntime, NextLogin)] = [
            ("on", .running, .on), ("off", .unloaded, .off),
            ("loaded-only", .loaded, .off), ("configured-only", .unloaded, .on),
            ("partial-failure", .unloaded, .off), ("confirmation", .running, .off)
        ]
        for (name, runtime, next) in cases {
            let agent = FakeAgent(runtime, next, pinned: true)
            let model = AutostartModel(service: agent, application: FakeMenuLogin())
            let store = StatusStore(startup: model, fetch: { throw CancellationError() }, now: { Fixtures.time })
            store.accept(FingerHarness.status([1, 3, 5]))
            model.check()
            await model.work?.value
            XCTAssertEqual(agent.calls, [.inspect])
            if name == "confirmation" {
                model.review(enable: true)
                let sheet = StartupConfirmation(change: try XCTUnwrap(model.preview), cancel: model.dismiss,
                                                confirm: model.confirm)
                try Offscreen.capture(sheet, name: "startup-confirmation", width: UI.fingerSheetWidth)
                sheet.cancel()
                XCTAssertEqual(agent.fileWrites, 0)
                continue
            }
            if name == "partial-failure" {
                agent.onApply = { [unowned agent] _ in
                    agent.state = FakeAgent(.unloaded, .on, pinned: true).state
                    return false
                }
                model.review(enable: true)
                model.confirm()
                await model.work?.value
                await store.request?.value
                XCTAssertEqual(model.result, .partial)
            }
            let view = SettingsContent(pane: general, store: store, version: .current,
                                       password: PasswordFixture.model(), fingers: FingerHarness.inert(store))
            try Offscreen.capture(view, name: "startup-\(name)", width: UI.settingsWidth, height: general.height)
            if name == "on" {
                XCTAssertEqual(store.reading.rows.count, 5)
                let card = StatusCard(reading: store.reading, copy: { _ in XCTFail() })
                try Offscreen.capture(card, name: "startup-menu", width: UI.cardWidth)
            }
        }
    }

    @MainActor func testFingerListAndCountAppearances() async throws {
        typealias H = FingerHarness
        let names = [1: "Left thumb", 2: "Right index", 5: "Right thumb", 9: "Left index"]
        let named = H.status([1, 2, 5, 9], labels: names)
        for (state, reading) in [("empty", H.status()), ("named", named),
                                  ("unnamed", H.status([1, 2, 4], labels: names)),
                                  ("full", H.status(Array(1...200), labels: names))] {
            let h = H(reading)
            await h.open()
            let form = SettingsContent(pane: .fingers, store: h.store, version: .current,
                                       password: PasswordFixture.model(), fingers: h.model)
            try Offscreen.capture(form, name: "fingers-\(state)", width: UI.settingsWidth,
                                  height: SettingsPane.fingers.height)
            XCTAssertTrue(h.sessions == 0 && h.sent.isEmpty)
            h.model.deactivate()
        }
        try Offscreen.capture(StatusCard(reading: Fixtures.card(named), copy: { _ in XCTFail() }),
                              name: "fingers-count", width: UI.cardWidth)
    }

    @MainActor func testEnrolmentAppearancesFromScriptedStages() async throws {
        typealias H = FingerHarness
        let h = H()
        await h.open()
        h.replies = [h.current, H.status(seq: 11, stage: .place), H.status(seq: 12, stage: .lift),
                     H.status(seq: 13, stage: .second), H.status(seq: 14, stage: .enrolled(1)),
                     H.status([1], seq: 14, stage: .enrolled(1))]
        var captured: [String] = []
        h.onWait = { [unowned h] in
            let name: String
            switch h.model.phase {
            case .place: name = "place"
            case .lift: name = "lift"
            case .second: name = "second"
            default: return
            }
            try Offscreen.capture(FingerSheet(model: h.model), name: "fingers-\(name)", width: UI.fingerSheetWidth)
            captured.append(name)
        }
        await h.run(.enrol(1))
        XCTAssertEqual(captured, ["place", "lift", "second"])
        XCTAssertEqual(h.model.phase, .result(.enrolled))
        XCTAssertTrue(h.store.reading.rows.first { $0.name == "Enrolled" }?.value == "1 of 200")
        try Offscreen.capture(FingerSheet(model: h.model), name: "fingers-success", width: UI.fingerSheetWidth)
        for (name, outcome) in [("failure", FingerResult.failure), ("timeout", .timeout)] {
            let attempt = H()
            await attempt.open()
            if outcome == .failure { attempt.replies = [attempt.current, H.status(seq: 11, stage: .failed)] }
            await attempt.run(.enrol(1))
            await attempt.store.request?.value
            XCTAssertEqual(attempt.model.phase, .result(outcome))
            try Offscreen.capture(FingerSheet(model: attempt.model), name: "fingers-\(name)", width: UI.fingerSheetWidth)
            XCTAssertTrue(attempt.sent == [.enrol(1)])
        }
    }

    @MainActor func testRenameAndDestructiveConfirmationAppearances() async throws {
        typealias H = FingerHarness
        let row = FingerSlot(id: 3, label: "Right thumb")
        let h = H(H.status([3], labels: [3: "Right thumb"]))
        await h.open()
        h.model.review(.delete(row))
        try Offscreen.capture(FingerSheet(model: h.model), name: "fingers-delete", width: UI.fingerSheetWidth)
        h.model.dismiss()
        XCTAssertTrue(h.sent.isEmpty && h.sessions == 0)
        h.onSend = { [unowned h] command in
            if case .pause(let paused) = command { h.current = H.status([3], labels: [3: "Right thumb"], paused: paused) }
        }
        h.onWait = { try await Task.sleep(for: .seconds(120)) }
        h.model.review(.name(row))
        h.model.confirm()
        try await h.until { h.model.canEdit }
        try Offscreen.capture(FingerSheet(model: h.model), name: "fingers-rename", width: UI.fingerSheetWidth)
        h.model.dismiss()
        await h.model.work?.value
        XCTAssertTrue(h.sent == [.pause(true), .pause(false)])
    }

    @MainActor func testFullDestinationAndConfirmationAppearances() async throws {
        let serial = String(repeating: "Test-123", count: 8)
        let board = try XCTUnwrap(BoardAccount(serial))
        let model = PasswordFixture.model(board: board)
        model.activate()
        await model.work?.value
        let pane = SettingsPane.password
        let store = StatusStore(fetch: { throw CancellationError() })
        let form = SettingsContent(pane: pane, store: store, version: .current, password: model,
                                   fingers: FingerHarness.inert(store))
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
        let version = AppVersion(version: "0.1.2", build: "5")
        let pane = SettingsPane.password
        func capture(_ model: PasswordModel, _ state: String) throws {
            let form = SettingsContent(pane: pane, store: store, version: version, password: model,
                                       fingers: FingerHarness.inert(store))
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
        let store = StatusStore(startup: AutostartModel(application: FakeMenuLogin()),
                                fetch: { Fixtures.snapshot() }, now: { Fixtures.time })
        store.refresh()
        await store.request?.value
        for pane in SettingsPane.allCases where pane != .password && pane != .fingers {
            let view = SettingsContent(pane: pane, store: store, version: .init(version: "0.1.2", build: "5"),
                                       password: PasswordFixture.model(), fingers: FingerHarness.inert(store))
            try Offscreen.capture(view, name: "settings-\(pane.rawValue.lowercased())",
                                  width: UI.settingsWidth, height: pane.height)
        }
    }

    @MainActor func testStatusCardAppearances() async throws {
        let normal = FingerHarness.status([1, 2, 5])
        var preferred = normal
        preferred.preferredBoard = true
        let cases: [(String, CardReading)] = [
            ("checking", .checking),
            ("fresh", Fixtures.card(normal)),
            ("refreshing", Fixtures.card(normal, refreshing: true)),
            ("disconnected", Fixtures.card(Fixtures.snapshot(connected: false))),
            ("ambiguous", Fixtures.card(Fixtures.snapshot(connected: false, ambiguous: true))),
            ("preferred-board", Fixtures.card(preferred)),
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
