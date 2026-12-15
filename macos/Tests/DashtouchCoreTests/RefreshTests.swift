import XCTest
@testable import DashtouchCore

@MainActor
private final class RefreshHarness {
    var now = Date(timeIntervalSince1970: 10)
    var requests: [CheckedContinuation<StatusSnapshot, Error>] = []
    var ticks: [CheckedContinuation<Void, Never>] = []

    func makeStore() -> StatusStore {
        StatusStore(fetch: { try await self.fetch() }, now: { self.now }, wait: { duration in
            XCTAssertEqual(duration, .seconds(5))
            await withCheckedContinuation { self.ticks.append($0) }
        })
    }

    private func fetch() async throws -> StatusSnapshot {
        try await withCheckedThrowingContinuation { requests.append($0) }
    }

    func pending(_ count: Int, ticks tickCount: Int = 0) async throws {
        for _ in 0..<1000 {
            if requests.count == count && ticks.count == tickCount { return }
            await Task.yield()
        }
        throw HarnessError.unexpectedWork
    }

    private enum HarnessError: Error { case unexpectedWork }
}

@MainActor
final class RefreshTests: XCTestCase {
    private func snapshot(_ connected: Bool) -> StatusSnapshot {
        StatusSnapshot(connected: connected, portProblem: false, sensor: "unknown", paused: false,
                       rebootRequired: false, gate: false, denial: nil, sensorState: nil)
    }

    func testLaunchRefreshSurvivesClosingAndStopIsFinal() async {
        let reading = snapshot(true)
        let store = StatusStore { reading }
        store.refresh()
        store.setMenuOpen(false)
        await store.request?.value
        XCTAssertEqual(store.snapshot, reading)
        store.stop()
        store.setMenuOpen(true)
        store.refresh()
        XCTAssertNil(store.request)
        XCTAssertNil(store.polling)
    }

    func testFailureRetryStaleRecoveryAndTimestamp() async throws {
        let clock = RefreshHarness()
        let store = clock.makeStore()
        store.refresh()
        store.refresh()
        XCTAssertTrue(store.isRefreshing)
        XCTAssertFalse(store.failed)
        XCTAssertNil(store.snapshot)
        try await clock.pending(1)
        clock.requests.removeFirst().resume(throwing: URLError(.timedOut))
        await store.request?.value
        XCTAssertTrue(store.failed)
        XCTAssertNil(store.lastSuccess)
        XCTAssertNil(store.snapshot)

        store.refresh()
        XCTAssertTrue(store.failed)
        try await clock.pending(1)
        let first = clock.now.addingTimeInterval(2)
        clock.now = first
        clock.requests.removeFirst().resume(returning: snapshot(false))
        await store.request?.value
        XCTAssertFalse(store.failed)
        XCTAssertEqual(store.lastSuccess, first)
        XCTAssertEqual(store.snapshot, snapshot(false))

        clock.now = first.addingTimeInterval(20)
        store.refresh()
        try await clock.pending(1)
        XCTAssertTrue(store.isRefreshing)
        XCTAssertEqual(store.snapshot, snapshot(false))
        clock.requests.removeFirst().resume(throwing: URLError(.cannotConnectToHost))
        await store.request?.value
        XCTAssertTrue(store.failed)
        XCTAssertEqual(store.snapshot, snapshot(false))
        XCTAssertEqual(store.lastSuccess, first)

        store.refresh()
        try await clock.pending(1)
        clock.requests.removeFirst().resume(returning: snapshot(true))
        await store.request?.value
        XCTAssertEqual(store.snapshot, snapshot(true))
        XCTAssertEqual(store.lastSuccess, clock.now)
        XCTAssertFalse(store.failed)
        XCTAssertFalse(store.isRefreshing)
    }

    func testVisibleTicksCoalesceCloseReopenAndRejectLateReplies() async throws {
        let clock = RefreshHarness()
        let store = clock.makeStore()
        store.refresh()
        store.setMenuOpen(true)
        store.setMenuOpen(true)
        try await clock.pending(1, ticks: 1)
        clock.ticks.removeFirst().resume()
        try await clock.pending(1, ticks: 1)
        clock.requests.removeFirst().resume(returning: snapshot(false))
        await store.request?.value

        clock.ticks.removeFirst().resume()
        try await clock.pending(1, ticks: 1)
        let late = try XCTUnwrap(store.request)
        let oldTimer = try XCTUnwrap(store.polling)
        store.setMenuOpen(false)
        XCTAssertTrue(oldTimer.isCancelled)
        XCTAssertTrue(late.isCancelled)
        clock.ticks.removeFirst().resume()
        await oldTimer.value
        XCTAssertNil(store.request)
        XCTAssertTrue(clock.ticks.isEmpty)

        store.setMenuOpen(true)
        try await clock.pending(2, ticks: 1)
        clock.requests.removeLast().resume(returning: snapshot(true))
        await store.request?.value
        let stamp = clock.now
        clock.now.addTimeInterval(30)
        clock.requests.removeFirst().resume(returning: snapshot(false))
        await late.value
        XCTAssertEqual(store.snapshot, snapshot(true))
        XCTAssertEqual(store.lastSuccess, stamp)

        store.refresh()
        try await clock.pending(1, ticks: 1)
        let timer = try XCTUnwrap(store.polling)
        let request = try XCTUnwrap(store.request)
        store.stop()
        XCTAssertTrue(timer.isCancelled)
        XCTAssertTrue(request.isCancelled)
        clock.ticks.removeFirst().resume()
        clock.requests.removeFirst().resume(throwing: CancellationError())
        await timer.value
        await request.value
        XCTAssertFalse(store.failed)
        XCTAssertFalse(store.isRefreshing)
        XCTAssertEqual(store.snapshot, snapshot(true))
        XCTAssertNil(store.polling)
    }

    func testExplicitRecheckJoiningATickSurvivesMenuClose() async throws {
        let clock = RefreshHarness()
        let store = clock.makeStore()
        store.setMenuOpen(true)
        try await clock.pending(1, ticks: 1)
        clock.requests.removeFirst().resume(returning: snapshot(false))
        await store.request?.value
        clock.ticks.removeFirst().resume()
        try await clock.pending(1, ticks: 1)
        let tick = try XCTUnwrap(store.request)
        store.refresh()
        store.setMenuOpen(false)
        clock.ticks.removeFirst().resume()
        clock.requests.removeFirst().resume(returning: snapshot(true))
        await tick.value
        XCTAssertFalse(tick.isCancelled)
        XCTAssertEqual(store.snapshot?.connected, true)
        XCTAssertNil(store.polling)
    }
}
