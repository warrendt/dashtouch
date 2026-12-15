import XCTest
@testable import DashtouchCore

@MainActor final class FingerLifecycleTests: XCTestCase {
    private typealias H = FingerHarness

    @MainActor private final class Gate {
        var pending: CheckedContinuation<Void, Never>?
        func hold() async { await withCheckedContinuation { pending = $0 } }
        func open() { pending?.resume(); pending = nil }
    }

    func testIdleQuitSynchronouslyDismissesReviewWithoutReply() async {
        let h = H()
        await h.open()
        h.model.review(.enrol(1))
        XCTAssertFalse(FingerTermination().deferQuit(for: h.model) { XCTFail() })
        XCTAssertFalse(h.model.active)
        XCTAssertEqual(h.model.phase, .idle)
        XCTAssertTrue(h.sent.isEmpty && h.sessions == 0)
    }

    func testQuitDuringAuthorisationOrPreflightPreventsDispatch() async throws {
        for auth in [true, false] {
            let h = H(), gate = Gate(), quit = FingerTermination()
            let model = FingersModel(store: h.store, begin: { _ in
                if auth { await gate.hold() }
                return h
            })
            model.activate()
            await h.store.request?.value
            h.onRead = { if !auth { await gate.hold() } }
            model.review(.enrol(1))
            model.confirm()
            try await h.until { gate.pending != nil }
            var replies = 0
            XCTAssertTrue(quit.deferQuit(for: model) { replies += 1 })
            XCTAssertFalse(model.active)
            XCTAssertEqual(replies, 0)
            h.onRead = nil
            gate.open()
            try await h.until { replies == 1 }
            XCTAssertNil(model.work)
            XCTAssertTrue(h.sent.isEmpty)
        }
    }

    func testCloseAndQuitDrainAcquisitionRenewalLabelAndRelease() async throws {
        let histories: [[FingerCommand]] = [[.pause(true)], [.pause(true), .pause(true)],
            [.pause(true), .label(3, "Sample")], [.pause(true), .pause(false)]]
        for history in histories {
            let h = H(H.status([3])), send = Gate(), ack = Gate(), quit = FingerTermination()
            await h.open()
            h.onSend = { [unowned h] command in
                if h.sent == history { await send.hold() }
                if case .pause(let flag) = command { h.current = H.status([3], paused: flag) }
                if command == .pause(false) { h.onRead = { await ack.hold() } }
            }
            h.onWait = { [unowned h] in
                switch history.last {
                case .label:
                    h.model.draft = "Sample"
                    h.model.reviewName()
                    h.model.confirmName()
                case .pause(false): h.model.cancel()
                default: break
                }
            }
            h.model.review(.name(FingerSlot(id: 3, label: nil)))
            h.model.confirm()
            try await h.until { send.pending != nil }
            h.model.deactivate()
            var replies = 0
            XCTAssertTrue(quit.deferQuit(for: h.model) { replies += 1 })
            XCTAssertTrue(quit.deferQuit(for: h.model) { XCTFail("Duplicate reply") })
            XCTAssertFalse(h.model.canEdit)
            XCTAssertTrue(h.sent == history)
            send.open()
            try await h.until { ack.pending != nil }
            XCTAssertEqual(replies, 0)
            h.onRead = nil
            ack.open()
            try await h.until { replies == 1 }
            XCTAssertEqual(h.model.phase, .idle)
            XCTAssertFalse(h.model.releaseUnconfirmed)
            XCTAssertTrue(h.sent == (history.last == .pause(false) ? history : history + [.pause(false)]))
        }
    }

    func testOneDeadlineIncludesReleaseAndIgnoresLateCompletion() async throws {
        let h = H(H.status([3])), release = Gate(), clock = Gate()
        await h.open()
        h.onSend = { command in if command == .pause(false) { await release.hold() } }
        h.model.review(.name(FingerSlot(id: 3, label: nil)))
        h.model.confirm()
        try await h.until { release.pending != nil }
        var waits: [Duration] = [], replies = 0
        let quit = FingerTermination(wait: { waits.append($0); await clock.hold() })
        XCTAssertTrue(quit.deferQuit(for: h.model) { replies += 1 })
        XCTAssertTrue(quit.deferQuit(for: h.model) { XCTFail() })
        try await h.until { clock.pending != nil }
        XCTAssertEqual(waits, [.seconds(8)])
        XCTAssertEqual(replies, 0)
        clock.open()
        try await h.until { replies == 1 }
        XCTAssertNotNil(h.model.work)
        XCTAssertFalse(quit.deferQuit(for: h.model) { XCTFail() })
        release.open()
        await h.model.work?.value
        await Task.yield()
        XCTAssertEqual(replies, 1)
        XCTAssertEqual(h.model.phase, .idle)
        XCTAssertTrue(h.sent == [.pause(true), .pause(false)])
    }
}
