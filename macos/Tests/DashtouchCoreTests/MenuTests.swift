import AppKit
import SwiftUI
import XCTest
@testable import DashtouchCore

final class MenuTests: XCTestCase {
    @MainActor func testOpeningUsesOneHostedCardAndQuitDispatchesOnlyExit() async throws {
        _ = NSApplication.shared
        var visibility: [Bool] = []
        var commands: [MenuCommand] = []
        let reading = Fixtures.card(Fixtures.snapshot(connected: false))
        let menu = StatusMenu(read: { reading }, visibility: { visibility.append($0) },
                              perform: { commands.append($0) }, copy: { _ in XCTFail() })
        menu.menuNeedsUpdate(menu.menu)
        menu.menuNeedsUpdate(menu.menu)
        menu.menuWillOpen(menu.menu)
        let hosted = menu.menu.items.compactMap(\.view)
        XCTAssertEqual(menu.menu.items.map { $0.view != nil ? "card" : $0.isSeparatorItem ? "-" : $0.title },
                       ["card", "-", "Refresh", "Settings…", "About Dashtouch", "-", "Quit Dashtouch"])
        XCTAssertEqual(menu.menu.items.map(\.keyEquivalent), ["", "", "r", ",", "", "", "q"])
        XCTAssertEqual(hosted.count, 1)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(hosted.first).frame.width, 310)
        let card = try XCTUnwrap(menu.menu.items.first?.view as? NSHostingView<StatusCard>)
        XCTAssertEqual(card.rootView.reading.rows.map(\.value), ["Not connected", "Not checked", "Unavailable", "Unknown"])
        menu.menuDidClose(menu.menu)
        XCTAssertEqual(visibility, [true, false])
        let quit = try XCTUnwrap(menu.menu.items.last)
        XCTAssertEqual(quit.keyEquivalent, "q")
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(quit.action), to: quit.target, from: quit))
        XCTAssertEqual(commands, [.quit])
    }

    func testIconStatesHaveDifferentShapes() {
        XCTAssertEqual(Set(BarState.allCases.map(\.symbol)).count, 4)
    }

    @MainActor func testLiveCardResizesWithoutReplacingTheTrackingMenu() async throws {
        _ = NSApplication.shared
        var reading = CardReading.checking
        let menu = StatusMenu(read: { reading }, visibility: { _ in }, perform: { _ in }, copy: { _ in })
        menu.menuNeedsUpdate(menu.menu)
        let host = try XCTUnwrap(menu.menu.items.first?.view as? NSHostingView<StatusCard>)
        let commands = menu.menu.items
        let initial = host.frame.height
        reading = Fixtures.card(Fixtures.snapshot(), failed: true)
        menu.updateCard()
        XCTAssertEqual(host.rootView.reading, reading)
        XCTAssertGreaterThan(host.frame.height, initial)
        XCTAssertEqual(menu.menu.items, commands)
        for state in BarState.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: state.symbol, accessibilityDescription: nil))
        }
    }

    func testSensorPrecedence() {
        XCTAssertEqual(Fixtures.snapshot(ambiguous: true).deviceReading.value, "Multiple boards")
        XCTAssertEqual(Fixtures.snapshot(ambiguous: true).sensorReading.condition, .neutral)
        XCTAssertEqual(Fixtures.snapshot(reboot: true).sensorReading.value, "Power cycle needed")
        XCTAssertEqual(Fixtures.snapshot(health: "warn").sensorReading.condition, .warning)
        XCTAssertEqual(Fixtures.snapshot(health: "bad").sensorReading.condition, .problem)
        XCTAssertEqual(Fixtures.snapshot(health: nil).sensorReading.condition, .neutral)
        XCTAssertEqual(Fixtures.snapshot(sensor: "unknown").sensorReading.condition, .neutral)
    }

    func testTypingReportsLastRefusalSeparatelyFromCurrentPauseAndCapability() {
        XCTAssertEqual(Fixtures.snapshot(paused: true, denial: "stopped").typingReading.value, "Paused")
        XCTAssertEqual(Fixtures.snapshot(denial: "paused").typingReading.value, "Blocked while paused")
        XCTAssertEqual(Fixtures.snapshot(gate: false).typingReading.value, "Chunk checks unconfirmed")
        XCTAssertEqual(Fixtures.snapshot().typingReading.value, "Chunk checks supported")
        for code in ["secure_input_off", "unsupported_focus", "unavailable", "stopped", "synthetic-private"] {
            let reading = Fixtures.card(Fixtures.snapshot(denial: code))
            XCTAssertEqual(reading.state, .attention)
            XCTAssertFalse(reading.rows.first { $0.name == "Typing" }!.value.contains(code))
            XCTAssertTrue(reading.subtitle.contains("partial input"))
        }
    }

    @MainActor func testEnrolledCountUsesOnlyOccupiedSlotsAndNeverIncludesLabels() async {
        let snapshot = FingerHarness.status([3, 7], labels: [3: "Marker", 8: "Orphan"])
        let card = Fixtures.card(snapshot)
        XCTAssertEqual(card.rows.first { $0.name == "Enrolled" }?.value, "2 of 200")
        XCTAssertFalse(String(describing: card).contains("Marker"))
        XCTAssertEqual(Fixtures.card(FingerHarness.status()).rows.last?.value, "0 of 200")
        XCTAssertEqual(Fixtures.card(Fixtures.snapshot()).rows.last?.value, "Unknown")
        XCTAssertEqual(Fixtures.card(snapshot, failed: true).badge, "Stale")
        XCTAssertEqual(Fixtures.card(FingerHarness.status([1], connected: false)).rows.last?.value, "Unknown")
    }

    func testRefreshFailureKeepsReadingsButNeverLooksFresh() {
        let good = Fixtures.card(Fixtures.snapshot())
        let stale = Fixtures.card(Fixtures.snapshot(), failed: true)
        XCTAssertEqual(stale.rows, good.rows)
        XCTAssertEqual(stale.checked, good.checked)
        XCTAssertEqual(stale.badge, "Stale")
        XCTAssertNotEqual(stale.state, .fresh)
        XCTAssertEqual(Fixtures.card(nil, failed: true).state, .unavailable)
        XCTAssertTrue(Fixtures.card(nil, failed: true).rows.isEmpty)
    }
}

enum Fixtures {
    static let time = Date(timeIntervalSince1970: 1_797_345_000)

    static func snapshot(connected: Bool = true, ambiguous: Bool = false, sensor: String = "ok",
                         paused: Bool = false, reboot: Bool = false, gate: Bool = true,
                         denial: String? = nil, health: String? = "ok") -> StatusSnapshot {
        StatusSnapshot(connected: connected, portProblem: ambiguous, sensor: sensor, paused: paused,
                       rebootRequired: reboot, gate: gate, denial: denial, sensorState: health)
    }

    static func card(_ snapshot: StatusSnapshot?, refreshing: Bool = false, failed: Bool = false) -> CardReading {
        .make(snapshot: snapshot, checked: snapshot == nil ? nil : time, refreshing: refreshing,
              failed: failed, now: time.addingTimeInterval(120))
    }
}
