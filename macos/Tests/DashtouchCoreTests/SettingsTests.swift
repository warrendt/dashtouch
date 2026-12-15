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
        let settings = SettingsWindow(store: store, version: .init(version: "1.0", build: "5"))
        let window = settings.window
        let tabs = try XCTUnwrap(window.contentViewController as? NSTabViewController)
        XCTAssertEqual(tabs.tabStyle, .toolbar)
        XCTAssertEqual(tabs.tabViewItems.map(\.label), ["General", "Integrations", "Advanced", "About"])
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
        tabs.selectedTabViewItemIndex = 2
        XCTAssertEqual(selection, .advanced)
        XCTAssertEqual(window.title, "Advanced")
        XCTAssertNil(store.polling)
        XCTAssertNil(store.request)
    }

    @MainActor func testRecheckAndRefreshShareOneReading() async throws {
        let store = StatusStore(fetch: { Fixtures.snapshot(gate: false) }, now: { Fixtures.time })
        let pane = SettingsContent(pane: .integrations, store: store, version: .current)
        pane.store.refresh()
        let first = store.request
        store.refresh()
        XCTAssertNotNil(first)
        XCTAssertEqual(store.request, first)
        await first?.value
        XCTAssertEqual(pane.store.reading, store.reading)
        XCTAssertEqual(pane.store.reading.rows.last?.value, "Chunk checks unconfirmed")
        XCTAssertNil(store.polling)
    }
}
