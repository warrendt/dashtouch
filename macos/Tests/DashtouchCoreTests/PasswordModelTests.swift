import Foundation
import XCTest
@testable import DashtouchCore

actor RecordingWriter: KeychainWriting {
    private(set) var calls = 0
    private(set) var matchedTarget = false
    private let outcome: WriteOutcome
    private let suspend: Bool
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ outcome: WriteOutcome = .saved, suspend: Bool = false) {
        self.outcome = outcome
        self.suspend = suspend
    }

    func write(_ bytes: Data, for account: BoardAccount) async -> WriteOutcome {
        calls += 1
        matchedTarget = account == PasswordFixture.board && PasswordRules.accepts(bytes)
        if suspend { await withCheckedContinuation { continuation = $0 } }
        return outcome
    }

    func release() { continuation?.resume(); continuation = nil }

    func waitForDispatch() async throws {
        for _ in 0..<1000 {
            if continuation != nil { return }
            await Task.yield()
        }
        throw CancellationError()
    }
}

private actor DelayedIdentity {
    var pending: CheckedContinuation<BoardIdentity, Never>?

    func check(_ expected: BoardAccount?) async -> BoardIdentity {
        guard expected != nil else { return .success(PasswordFixture.board) }
        return await withCheckedContinuation { pending = $0 }
    }

    func finish() {
        pending?.resume(returning: .success(PasswordFixture.board))
        pending = nil
    }
}

enum PasswordFixture {
    static let board = BoardAccount("Demo-Board_07")!

    @MainActor static func model(_ outcome: WriteOutcome = .saved, board: BoardAccount = board) -> PasswordModel {
        PasswordModel(resolve: { _ in .success(board) }, writer: RecordingWriter(outcome), refresh: {})
    }

    @MainActor static func enter(_ model: PasswordModel) {
        model.editor.wrappedValue = String(repeating: "X", count: 10)
    }
}

@MainActor final class PasswordModelTests: XCTestCase {
    func testConfirmationIsRequiredAndOutcomesClearTheEditor() async {
        for outcome in [WriteOutcome.saved, .cancelled, .denied, .failed] {
            let writer = RecordingWriter(outcome)
            var refreshes = 0
            let model = PasswordModel(resolve: { _ in .success(PasswordFixture.board) }, writer: writer,
                                      refresh: { refreshes += 1 })
            model.activate()
            await model.work?.value
            XCTAssertTrue(model.isEmpty)
            XCTAssertFalse(model.canReview)
            PasswordFixture.enter(model)
            model.confirm()
            model.review()
            XCTAssertFalse(model.canEdit)
            XCTAssertTrue(model.confirmation == PasswordFixture.board)
            let before = await writer.calls
            XCTAssertEqual(before, 0)
            model.confirm()
            model.confirm()
            XCTAssertTrue(model.isEmpty && model.saving)
            await model.work?.value
            let target = await writer.matchedTarget
            let calls = await writer.calls
            XCTAssertTrue(target)
            XCTAssertEqual(calls, 1)
            XCTAssertTrue(model.isEmpty && !model.saving)
            XCTAssertEqual(model.result, outcome)
            XCTAssertEqual(refreshes, 1)
            model.deactivate()
        }
    }

    func testInvalidInputAndDismissedConfirmationCannotWrite() async {
        let writer = RecordingWriter()
        let model = PasswordModel(resolve: { _ in .success(PasswordFixture.board) }, writer: writer, refresh: {})
        model.activate()
        await model.work?.value
        model.editor.wrappedValue = String(repeating: " ", count: 4)
        model.review()
        XCTAssertFalse(model.canReview)
        XCTAssertNil(model.confirmation)
        let old = model.editor
        PasswordFixture.enter(model)
        model.review()
        model.cancel()
        old.wrappedValue = "late"
        model.confirm()
        let count = await writer.calls
        XCTAssertEqual(count, 0)
        XCTAssertTrue(model.isEmpty && old.wrappedValue.isEmpty)
        XCTAssertEqual(model.result, .cancelled)
        model.deactivate()
    }

    func testNewStatusMustStillMatchBeforeDispatch() async {
        for answer in [BoardIdentity.failure(.unavailable), .failure(.disconnected), .failure(.ambiguous),
                       .failure(.missing), .success(BoardAccount("Changed")!)] {
            let writer = RecordingWriter()
            let model = PasswordModel(resolve: { expected in
                expected == nil ? .success(PasswordFixture.board) : answer
            }, writer: writer, refresh: { XCTFail() })
            model.activate()
            await model.work?.value
            PasswordFixture.enter(model)
            model.review()
            model.confirm()
            await model.work?.value
            XCTAssertTrue(model.isEmpty && !model.saving && !model.canEdit)
            let count = await writer.calls
            XCTAssertEqual(count, 0)
            model.deactivate()
        }
    }

    func testStaleOrConflictingStatusRevokesReview() async {
        var now = ContinuousClock.now
        let model = PasswordModel(resolve: { _ in .success(PasswordFixture.board) }, writer: RecordingWriter(),
                                  refresh: { XCTFail() }, now: { now })
        model.activate()
        await model.work?.value
        PasswordFixture.enter(model)
        model.review()
        now = now.advanced(by: .seconds(61))
        model.confirm()
        XCTAssertEqual(model.identity, .failure(.expired))
        XCTAssertTrue(model.isEmpty)
        model.recheck()
        await model.work?.value
        PasswordFixture.enter(model)
        model.observe(.failure(.ambiguous))
        XCTAssertTrue(model.isEmpty && !model.canEdit)
        model.deactivate()
    }

    func testLateMatchingReadCannotWriteAfterCloseOrSharedRefreshFailure() async throws {
        for close in [true, false] {
            let resolver = DelayedIdentity()
            let writer = RecordingWriter()
            let model = PasswordModel(resolve: { await resolver.check($0) }, writer: writer, refresh: { XCTFail() })
            let store = StatusStore(fetch: { throw URLError(.timedOut) })
            store.onIdentity = { model.observe($0) }
            model.activate()
            await model.work?.value
            PasswordFixture.enter(model)
            model.review()
            model.confirm()
            let request = try XCTUnwrap(model.work)
            for _ in 0..<1000 {
                if await resolver.pending != nil { break }
                await Task.yield()
            }
            guard await resolver.pending != nil else { return XCTFail("No revalidation") }
            if close {
                model.deactivate()
                model.activate()
                await model.work?.value
            } else {
                store.refresh()
                await store.request?.value
                XCTAssertEqual(model.identity, .failure(.unavailable))
            }
            await resolver.finish()
            await request.value
            let count = await writer.calls
            XCTAssertEqual(count, 0)
            XCTAssertTrue(model.isEmpty && model.result == nil && !model.saving)
            model.deactivate()
        }
    }

    func testReopenWaitsForNonCooperativeWriteAndDiscardsItsReceipt() async throws {
        for outcome in [WriteOutcome.saved, .denied, .failed] {
            let writer = RecordingWriter(outcome, suspend: true)
            let model = PasswordModel(resolve: { _ in .success(PasswordFixture.board) }, writer: writer,
                                      refresh: { XCTFail() })
            model.activate()
            await model.work?.value
            PasswordFixture.enter(model)
            model.review()
            model.confirm()
            let old = try XCTUnwrap(model.work)
            try await writer.waitForDispatch()
            XCTAssertTrue(Fixtures.card(Fixtures.snapshot()).showingSave(model.saving).refreshing)
            model.deactivate()
            model.activate()
            PasswordFixture.enter(model)
            model.review()
            model.confirm()
            XCTAssertTrue(model.isEmpty && model.saving && !model.canEdit)
            await writer.release()
            await old.value
            await model.work?.value
            let calls = await writer.calls
            XCTAssertEqual(calls, 1)
            XCTAssertTrue(model.isEmpty && model.canEdit && model.confirmation == nil && model.result == nil)
            model.deactivate()
        }
    }

    func testFailedPostWriteRefreshBlocksMoreWritesButKeepsReceipt() async {
        let store = StatusStore(fetch: { throw URLError(.timedOut) })
        let model = PasswordModel(resolve: { _ in .success(PasswordFixture.board) }, writer: RecordingWriter(),
                                  refresh: { store.refresh() })
        store.onIdentity = { model.observe($0) }
        model.activate()
        await model.work?.value
        PasswordFixture.enter(model)
        model.review()
        model.confirm()
        await model.work?.value
        await store.request?.value
        XCTAssertEqual(model.identity, .failure(.unavailable))
        XCTAssertEqual(model.result, .saved)
        XCTAssertTrue(model.isEmpty && !model.canEdit)
        model.deactivate()
    }
}
