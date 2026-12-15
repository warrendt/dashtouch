import AppKit
import XCTest
@testable import DashtouchCore

final class EvidenceTests: XCTestCase {
    @MainActor func testSettingsAppearances() async throws {
        let store = StatusStore(fetch: { Fixtures.snapshot() }, now: { Fixtures.time })
        store.refresh()
        await store.request?.value
        for pane in SettingsPane.allCases {
            let view = SettingsContent(pane: pane, store: store, version: .init(version: "0.1.0", build: "1"))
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
