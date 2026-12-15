import AppKit
import XCTest
@testable import DashtouchCore

@MainActor private final class WindowSpy: SettingsPresenting {
    var onSelect: ((SettingsPane) -> Void)?
    var events: [String] = []
    func present(_ pane: SettingsPane) { events.append(pane.rawValue) }
}

final class SettingsRouteTests: XCTestCase {
    @MainActor func testRepeatedDispatchActivatesAndReusesWindow() async throws {
        _ = NSApplication.shared
        let window = WindowSpy()
        let settings = SettingsController(selectedTab: "invalid", activate: { window.events.append("activate") }) {
            window.events.append("create")
            return window
        }
        let controller = StatusMenu(read: { .checking }, visibility: { _ in XCTFail() }, perform: {
            switch $0 {
            case .settings: settings.open()
            case .about: settings.open(.about)
            default: XCTFail()
            }
        }, copy: { _ in XCTFail() })
        controller.menuNeedsUpdate(controller.menu)
        func dispatch(_ command: MenuCommand) throws {
            let item = try XCTUnwrap(controller.menu.item(withTitle: command.rawValue))
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        }
        try dispatch(.settings)
        window.onSelect?(.integrations)
        try dispatch(.settings)
        try dispatch(.about)
        try dispatch(.settings)
        XCTAssertEqual(window.events, ["activate", "create", "General", "activate", "Integrations",
                                       "activate", "About", "activate", "About"])
    }
}

final class PaneTests: XCTestCase {
    @MainActor func testToolbarPanesAndWindowSizingWithoutDisplayingWindow() async throws {
        _ = NSApplication.shared
        let store = StatusStore(fetch: { throw URLError(.notConnectedToInternet) })
        let settings = SettingsWindow(store: store, version: .init(version: "1.0", build: "5"),
                                      password: PasswordFixture.model(), fingers: FingerHarness.inert(store))
        let window = settings.window
        let tabs = try XCTUnwrap(window.contentViewController as? NSTabViewController)
        XCTAssertEqual(tabs.tabStyle, .toolbar)
        XCTAssertEqual(tabs.tabViewItems.map(\.label), ["General", "Integrations", "Password", "Fingers", "Advanced", "About"])
        XCTAssertFalse(window.styleMask.contains(.resizable))
        XCTAssertFalse(window.styleMask.contains(.miniaturizable))
        var selection: SettingsPane?
        settings.onSelect = { selection = $0 }
        for (index, pane) in SettingsPane.allCases.enumerated() {
            settings.select(pane)
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertEqual(tabs.selectedTabViewItemIndex, index)
            XCTAssertEqual(selection, pane)
            XCTAssertEqual(window.title, pane.rawValue)
            XCTAssertEqual(window.contentLayoutRect.width, 540, accuracy: 1)
            XCTAssertEqual(window.contentLayoutRect.height, pane.height, accuracy: 1)
            XCTAssertTrue((320...640).contains(pane.height))
            XCTAssertFalse(window.isVisible)
        }
        tabs.selectedTabViewItemIndex = 4
        XCTAssertEqual(selection, .advanced)
        XCTAssertEqual(window.title, "Advanced")
        await store.request?.value
        XCTAssertNil(store.polling)
        XCTAssertNil(store.request)
    }

    @MainActor func testRecheckAndRefreshShareOneReading() async throws {
        let store = StatusStore(fetch: { Fixtures.snapshot(gate: false) }, now: { Fixtures.time })
        let pane = SettingsContent(pane: .integrations, store: store, version: .current,
                                   password: PasswordFixture.model(), fingers: FingerHarness.inert(store))
        pane.store.refresh()
        let first = store.request
        store.refresh()
        XCTAssertNotNil(first)
        XCTAssertEqual(store.request, first)
        await first?.value
        XCTAssertEqual(pane.store.reading, store.reading)
        XCTAssertEqual(pane.store.reading.rows.first { $0.name == "Typing" }?.value, "Chunk checks unconfirmed")
        XCTAssertNil(store.polling)
    }

    @MainActor func testPasswordStartsOnlyOnSelectionAndClearsOnNavigationOrClose() async throws {
        _ = NSApplication.shared
        let store = StatusStore(fetch: { throw URLError(.notConnectedToInternet) })
        let model = PasswordFixture.model()
        let settings = SettingsWindow(store: store, version: .current, password: model, fingers: FingerHarness.inert(store))
        XCTAssertNil(model.work)
        settings.select(.password)
        await model.work?.value
        PasswordFixture.enter(model)
        settings.select(.password)
        XCTAssertTrue(model.canReview)
        settings.select(.about)
        XCTAssertTrue(model.isEmpty && !model.active)
        settings.select(.password)
        await model.work?.value
        PasswordFixture.enter(model)
        model.review()
        XCTAssertNotNil(model.confirmation)
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: settings.window)
        XCTAssertFalse(settings.window.isVisible)
        XCTAssertTrue(model.isEmpty && !model.active && model.confirmation == nil)
        settings.select(.password)
        await model.work?.value
        XCTAssertTrue(model.isEmpty && model.canEdit && model.result == nil)
        settings.select(.general)
    }

    @MainActor func testFingerEditorReleasesOnEveryPresentationExit() async throws {
        _ = NSApplication.shared
        for exit in ["navigation", "close", "dismiss", "focus"] {
            let h = FingerHarness(FingerHarness.status([3]))
            let settings = SettingsWindow(store: h.store, version: .current, password: PasswordFixture.model(),
                                          fingers: h.model)
            XCTAssertFalse(h.model.active)
            XCTAssertEqual(h.reads, 0)
            settings.select(.fingers)
            await h.store.request?.value
            XCTAssertTrue(h.sent.isEmpty && h.sessions == 0)
            h.onSend = { [unowned h] command in
                if case .pause(let flag) = command { h.current = FingerHarness.status([3], paused: flag) }
            }
            h.onWait = { try await Task.sleep(for: .seconds(120)) }
            h.model.review(.name(FingerSlot(id: 3, label: nil)))
            h.model.confirm()
            try await h.until { h.model.canEdit }
            switch exit {
            case "navigation": settings.select(.about)
            case "close": NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: settings.window)
            case "focus": h.model.resignActive()
            default: h.model.dismiss()
            }
            XCTAssertFalse(h.model.canEdit)
            await h.model.work?.value
            XCTAssertTrue(h.sent == [.pause(true), .pause(false)])
            XCTAssertFalse(h.model.releaseUnconfirmed || settings.window.isVisible)
            XCTAssertEqual(h.model.phase, .idle)
        }
    }
}
