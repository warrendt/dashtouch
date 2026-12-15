import XCTest
@testable import DashtouchCore

@MainActor final class PauseTests: XCTestCase {
    private typealias H = FingerHarness
    private let target = FingerSlot(id: 3, label: nil)

    func testRenameExistingSlotConfirmsLabelAndVerifiesBeforeResuming() async throws {
        let h = H(H.status([3], labels: [3: "Original"]))
        await h.open()
        let row = try XCTUnwrap(h.model.index?.slots.first)
        h.model.review(.name(row))
        XCTAssertTrue(h.sent.isEmpty && h.sessions == 0)
        var seenDuringRelease = false
        h.onSend = { [unowned h] command in
            switch command {
            case .pause(true): h.current = H.status([3], labels: [3: "Original"], paused: true)
            case .label(let id, let label): h.current = H.status([id], labels: [id: label], paused: true)
            case .pause(false):
                seenDuringRelease = h.model.index?.slots.first?.label == "Replacement"
                h.current = H.status([3], labels: [3: "Replacement"])
            default: XCTFail("Unexpected command")
            }
        }
        h.onWait = { try await Task.sleep(for: .seconds(120)) }
        h.model.confirm()
        try await h.until { h.model.canEdit }
        XCTAssertTrue(h.model.draft == row.label && !h.model.validName)
        h.model.draft = "Replacement"
        h.model.reviewName()
        XCTAssertTrue(h.sent == [.pause(true)] && !h.model.canEdit)
        h.model.confirmName()
        await h.model.work?.value
        XCTAssertTrue(h.sent == [.pause(true), .label(3, "Replacement"), .pause(false)])
        XCTAssertTrue(seenDuringRelease && h.model.phase == .result(.renamed))
        XCTAssertFalse(h.current.paused || h.model.releaseUnconfirmed)
    }

    func testSaveOrRenewalFailureDrainsBeforeResume() async {
        for saving in [true, false] {
            let h = H(H.status([3]))
            await h.open()
            h.onSend = { [unowned h] command in
                if h.sent.count == 2 { throw URLError(.timedOut) }
                if case .pause(let flag) = command { h.current = H.status([3], paused: flag) }
            }
            h.onWait = { [unowned h] in
                if saving {
                    h.model.draft = "Sample"
                    h.model.reviewName()
                    h.model.confirmName()
                }
            }
            await h.run(.name(target))
            let second: FingerCommand = saving ? .label(3, "Sample") : .pause(true)
            XCTAssertTrue(h.sent == [.pause(true), second, .pause(false)])
            XCTAssertFalse(h.model.releaseUnconfirmed || h.model.canEdit || h.current.paused)
            XCTAssertNotEqual(h.model.phase, .result(.renamed))
        }
    }

    func testReplacementBoardNeverReceivesReleaseOrLabel() async {
        let h = H(H.status([3]))
        await h.open()
        h.onSend = { [unowned h] _ in h.current = H.status([3], paused: true, serial: "Other") }
        await h.run(.name(target))
        XCTAssertTrue(h.sent == [.pause(true)])
        XCTAssertTrue(h.model.releaseUnconfirmed && !h.model.canEdit)
    }

    private func editing() async -> H {
        let h = H(H.status([3]))
        await h.open()
        h.onSend = { [unowned h] command in
            if case .pause(let flag) = command { h.current = H.status([3], paused: flag) }
        }
        h.onWait = { try await Task.sleep(for: .seconds(120)) }
        h.model.review(.name(target))
        h.model.confirm()
        return h
    }

    func testPauseWaitsForAckRefreshesThenVerifiesLabelBeforeResume() async throws {
        let h = H(H.status([3]))
        await h.open()
        h.onSend = { [unowned h] command in
            switch command {
            case .pause(true) where h.sent.count == 1:
                h.replies = [H.status([3]), H.status([3], paused: true)]
            case .label(let id, let name): h.current = H.status([id], labels: [id: name], paused: true)
            case .pause(false): h.current = H.status([3], labels: [3: "Sample"])
            default: break
            }
        }
        let start = h.now
        h.onWait = { [unowned h] in
            if !h.current.paused { XCTAssertFalse(h.model.canEdit) }
            if h.sent.count == 2 {
                XCTAssertLessThanOrEqual(start.duration(to: h.now), .seconds(31))
                h.model.draft = "  Sample  "
                h.model.reviewName()
                XCTAssertEqual(h.model.phase, .reviewName)
                XCTAssertEqual(h.sent.count, 2)
                h.model.confirmName()
                h.model.confirmName()
            }
            if h.sent.count < 2 && start.duration(to: h.now) > .seconds(32) { throw CancellationError() }
        }
        await h.run(.name(target))
        XCTAssertEqual(h.model.phase, .result(.renamed))
        XCTAssertTrue(h.sent == [.pause(true), .pause(true), .label(3, "Sample"), .pause(false)])
        XCTAssertTrue(h.model.draft.isEmpty && !h.model.canEdit)
    }

    func testCancelAndRepeatedDismissalReleaseExactlyOnce() async throws {
        let h = await editing()
        try await h.until { h.model.canEdit }
        for bad in ["  ", "one\ntwo", String(repeating: "A", count: 65)] {
            h.model.draft = bad
            h.model.reviewName()
            XCTAssertTrue(h.model.canEdit)
        }
        h.model.cancel()
        h.model.cancel()
        await h.model.work?.value
        XCTAssertTrue(h.sent == [.pause(true), .pause(false)])
        XCTAssertFalse(h.model.releaseUnconfirmed)
    }

    func testMissingAckLostPauseTransportFailureAndDisconnectRelease() async {
        for mode in ["missing", "lost", "throw", "disconnect", "badLabel"] {
            let h = H(H.status([3]))
            await h.open()
            h.onSend = { [unowned h] command in
                if command == .pause(false) { h.current = H.status([3]); return }
                if mode == "throw" { throw CancellationError() }
                if mode != "missing" { h.current = H.status([3], paused: true) }
            }
            h.onWait = { [unowned h] in
                if mode == "missing" { XCTAssertFalse(h.model.canEdit); return }
                if mode == "lost" { h.current = H.status([3]); return }
                if mode == "disconnect" { h.current = H.status(connected: false); return }
                h.model.draft = "Sample"
                h.model.reviewName()
                h.model.confirmName()
            }
            await h.run(.name(target))
            XCTAssertTrue(h.sent.first == .pause(true) && h.sent.last == .pause(false))
            XCTAssertEqual(h.sent.filter { $0 == .pause(true) }.count, 1)
            XCTAssertNotEqual(h.model.phase, .result(.renamed))
            XCTAssertFalse(h.model.canEdit)
        }
    }

    func testForeignPauseIsLeftAlone() async {
        let h = H(H.status([3]))
        await h.open()
        h.current = H.status([3], paused: true)
        await h.run(.name(target))
        XCTAssertTrue(h.sent.isEmpty)
    }

    func testCloseDrainsSuspendedAcquisitionRenewalAndSaveBeforeRelease() async throws {
        for stopAt in ["acquire", "renew", "save"] {
            let h = H(H.status([3]))
            await h.open()
            var pending: CheckedContinuation<Void, Never>?
            h.onSend = { [unowned h] command in
                if command == .pause(false) { h.current = H.status([3]); return }
                h.current = H.status([3], paused: true)
                if (stopAt == "acquire" && h.sent.count == 1) || (stopAt != "acquire" && h.sent.count == 2) {
                    await withCheckedContinuation { pending = $0 }
                }
            }
            h.onWait = { [unowned h] in
                if stopAt == "save" {
                    h.model.draft = "Sample"
                    h.model.reviewName()
                    h.model.confirmName()
                }
            }
            h.model.review(.name(target))
            h.model.confirm()
            try await h.until { pending != nil }
            h.model.deactivate()
            XCTAssertFalse(h.model.canEdit)
            XCTAssertFalse(h.sent.contains(.pause(false)))
            pending?.resume()
            await h.model.work?.value
            XCTAssertTrue(h.model.draft.isEmpty)
            XCTAssertEqual(h.sent.filter { $0 == .pause(false) }.count, 1)
            XCTAssertTrue(h.sent.last == .pause(false))
        }
    }

    func testFailedReleaseIsReportedWithoutRetry() async throws {
        let h = await editing()
        try await h.until { h.model.canEdit }
        h.onSend = { _ in throw CancellationError() }
        h.model.cancel()
        await h.model.work?.value
        XCTAssertTrue(h.model.releaseUnconfirmed)
        XCTAssertTrue(h.sent == [.pause(true), .pause(false)])
    }
}
