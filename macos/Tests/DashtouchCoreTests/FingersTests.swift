import Foundation
import XCTest
@testable import DashtouchCore

private actor FingerHTTP {
    var posts = 0
    var checks = 0
    var authorisations = 0
    func answer(_ request: URLRequest) throws -> (Data, Int) {
        guard request.url?.host == "127.0.0.1", request.url?.port == 45678 else { throw URLError(.badURL) }
        switch (request.httpMethod, request.url?.path) {
        case ("GET", "/api/token"):
            authorisations += 1
            return (Data(#"{"token":"synthetic"}"#.utf8), 200)
        case ("POST", "/api/enroll"):
            posts += 1
            XCTAssertTrue(request.value(forHTTPHeaderField: "X-DT-Token") == "synthetic")
            return (Data(#"{"ok":true}"#.utf8), 202)
        case ("GET", "/api/status"):
            if posts == 1 { checks += 1 }
            let extra = checks == 0 ? #""event_seq":2,"enroll_stage":"","slots_used":[]"# :
                #""event_seq":3,"enroll_stage":"ENROLL_OK 1","slots_used":[1]"#
            let body = """
            {"connected":true,"sensor":"ok","paused":false,"fp_swap_reboot_required":false,
             "health":[{"id":"sensor","state":"ok","ok":true}],"cap":"200",\(extra)}
            """
            return (Data(body.utf8), 200)
        default: throw URLError(.unsupportedURL)
        }
    }
}

@MainActor final class FingerHarness: FingerSession {
    var current: StatusSnapshot
    var replies: [StatusSnapshot] = []
    var sent: [FingerCommand] = []
    var sessions = 0
    var reads = 0
    var now = ContinuousClock.now
    var onSend: ((FingerCommand) async throws -> Void)?
    var onRead: (() async throws -> Void)?
    var onWait: (() async throws -> Void)?
    var offline = false

    init(_ initial: StatusSnapshot = FingerHarness.status()) { current = initial }

    static func identifying(_ state: IdentifyStatus, label: String? = "old") -> StatusSnapshot {
        var value = status([2], labels: label.map { [2: $0] } ?? [:])
        value.fingers?.identify = state
        return value
    }

    static func inert(_ store: StatusStore) -> FingersModel {
        FingersModel(store: store, begin: { _ in XCTFail("Unexpected mutation session"); throw CancellationError() })
    }

    static func status(_ slots: [Int] = [], labels: [Int: String] = [:], cap: Int? = 200,
                       seq: Int? = 10, stage: FingerStage = .idle, paused: Bool = false,
                       connected: Bool = true, serial: String? = "Demo-Board") -> StatusSnapshot {
        var snapshot = Fixtures.snapshot(connected: connected, paused: paused)
        snapshot.boardSerial = serial.flatMap(BoardAccount.init)
        snapshot.originPort = 45678
        snapshot.fingers = FingerInventory(slots: slots.map { FingerSlot(id: $0, label: labels[$0]) },
                                           capacity: cap, sequence: seq, stage: stage)
        return snapshot
    }

    lazy var store = StatusStore(fetch: { [weak self] in
        guard let self else { throw CancellationError() }
        return try await self.status()
    }, wait: { _ in await Task.yield() })
    lazy var model: FingersModel = makeModel()

    private func makeModel() -> FingersModel {
        FingersModel(store: store, begin: { [unowned self] port in
            XCTAssertEqual(port, 45678)
            self.sessions += 1
            return self
        }, now: { [unowned self] in self.now }, wait: { [unowned self] duration in
            self.now = self.now.advanced(by: duration)
            try await self.onWait?()
        })
    }

    func status() async throws -> StatusSnapshot {
        reads += 1
        try await onRead?()
        if offline { throw URLError(.cannotConnectToHost) }
        if !replies.isEmpty { current = replies.removeFirst() }
        return current
    }

    func send(_ command: FingerCommand) async throws {
        sent.append(command)
        try await onSend?(command)
    }

    func open() async {
        model.activate()
        await store.request?.value
    }

    func until(_ condition: () -> Bool) async throws {
        for _ in 0..<2000 {
            if condition() { return }
            await Task.yield()
        }
        throw CancellationError()
    }

    func run(_ intent: FingerIntent) async {
        model.review(intent)
        model.confirm()
        await model.work?.value
    }
}

@MainActor final class FingersTests: XCTestCase {
    private typealias H = FingerHarness

    func testIdentifyRechecksIdleAndRejectsLateRead() async {
        for changed in [H.identifying(.waiting(UUID())), H.status([2]), H.status([2], paused: true)] {
            let h = H(H.identifying(.idle))
            await h.open()
            h.current = changed
            await h.run(.identify)
            XCTAssertTrue(h.sent.isEmpty)
        }
        let h = H(H.identifying(.idle))
        await h.open()
        h.onSend = { [unowned h] command in
            if case .identify(.start, let id) = command {
                h.current = H.identifying(.matched(id, 2))
                h.onRead = { [unowned h] in h.now = h.now.advanced(by: .seconds(25)) }
            }
        }
        await h.run(.identify)
        XCTAssertEqual(h.model.phase, .result(.timeout))
        XCTAssertNil(h.model.matchMessage)
    }

    func testIdentifyRejectsLostOrReplacedSessionAndTimesOut() async {
        let cases: [(FingerResult, (UUID) -> StatusSnapshot)] = [
            (.changed, { _ in H.identifying(.matched(UUID(), 2)) }),
            (.changed, { _ in H.identifying(.waiting(UUID())) }),
            (.changed, { H.identifying(.matched($0, 3)) }),
            (.expired, { _ in H.identifying(.idle) }),
            (.disconnected, { _ in H.status(connected: false) }),
            (.noMatch, { H.identifying(.noMatch($0)) }),
            (.timeout, { H.identifying(.waiting($0)) })
        ]
        for (expected, reply) in cases {
            let h = H(H.identifying(.idle))
            await h.open()
            let start = h.now
            h.onSend = { [unowned h] command in
                if case .identify(.start, let id) = command { h.current = reply(id) }
                else { XCTAssertEqual(h.model.phase, .finishing) }
            }
            await h.run(.identify)
            XCTAssertEqual(h.model.phase, .result(expected))
            XCTAssertNil(h.model.matchMessage)
            XCTAssertEqual(start.duration(to: h.now), expected == .timeout ? .seconds(25) : .zero)
            guard case .identify(.start, let id) = h.sent.first else { return XCTFail() }
            XCTAssertEqual(h.sent, [.identify(.start, id), .identify(.cancel, id)])
        }
    }

    func testIdentifyAmbiguousStartOrLostStatusStillCleansUp() async {
        for startFailed in [true, false] {
            let h = H(H.identifying(.idle))
            await h.open()
            h.onSend = { [unowned h] command in
                if case .identify(.start, let id) = command, !startFailed {
                    h.current = H.identifying(.waiting(id))
                } else { throw BoardProblem.unavailable }
            }
            h.onWait = { [unowned h] in h.offline = true }
            await h.run(.identify)
            XCTAssertEqual(h.model.phase, .result(.uncertain))
            XCTAssertTrue(h.model.identifyCleanupUnconfirmed)
            XCTAssertNil(h.model.matchMessage)
            XCTAssertEqual(h.sent.count, 2)
        }
    }

    func testIdentifyFreshLabelAndImmediateUnnamedMatch() async {
        for named in [true, false] {
            let h = H(H.identifying(.idle))
            await h.open()
            h.onSend = { [unowned h] command in
                guard case .identify(.start, let id) = command else { return }
                XCTAssertEqual(h.model.phase, .starting)
                if named { h.replies.append(H.identifying(.waiting(id))) }
                h.replies.append(H.identifying(.matched(id, 2), label: named ? "left index" : nil))
            }
            var waits = 0
            h.onWait = { [unowned h] in
                XCTAssertEqual(h.model.phase, .waiting)
                waits += 1
            }
            h.model.review(.identify)
            XCTAssertEqual(h.sessions, 0)
            h.model.confirm()
            h.model.confirm()
            await h.model.work?.value
            XCTAssertEqual(waits, named ? 1 : 0)
            XCTAssertEqual(h.model.matchedSlot?.id, 2)
            XCTAssertEqual(h.model.matchMessage, named ? "Matched slot 2: left index" : "Matched slot 2: Unnamed")
            XCTAssertEqual(h.sessions, 1)
        }
        let legacy = H(H.status([2]))
        await legacy.open()
        await legacy.run(.identify)
        XCTAssertNotNil(legacy.model.identifyGuidance)
        XCTAssertEqual(legacy.sessions, 0)
    }

    func testOnlyConfirmedIntentCrossesFakeHTTPAndRequiresReadAfterOK() async {
        let http = FingerHTTP()
        let client = StatusClient(readLink: { "http://127.0.0.1:45678/" }, transport: { try await http.answer($0) })
        let store = StatusStore(fetch: { try await client.fetch() })
        let model = FingersModel(store: store, begin: { try await client.beginFingerSession(port: $0) },
                                 wait: { _ in await Task.yield() })
        model.activate()
        await store.request?.value
        model.review(.enrol(1))
        let prior = await http.authorisations
        XCTAssertEqual(prior, 0)
        model.confirm()
        await model.work?.value
        let posts = await http.posts, checks = await http.checks, auth = await http.authorisations
        XCTAssertTrue(posts == 1 && checks == 2 && auth == 1)
        XCTAssertEqual(model.phase, .result(.enrolled))
    }

    func testRejectedDispatchNeverRetriesEvenOnPassiveRecovery() async {
        let h = H()
        await h.open()
        h.onSend = { _ in throw BoardProblem.unavailable }
        await h.run(.enrol(1))
        await h.store.request?.value
        XCTAssertEqual(h.model.phase, .result(.uncertain))
        XCTAssertTrue(h.sent == [.enrol(1)] && h.sessions == 1)
    }

    func testPassivePathsNeverMutate() async throws {
        let h = H()
        h.store.refresh() // launch
        await h.store.request?.value
        await h.open()
        h.store.setMenuOpen(true)
        try await h.until { h.reads >= 4 }
        h.store.setMenuOpen(false)
        h.offline = true
        h.store.refresh()
        await h.store.request?.value
        XCTAssertTrue(h.store.failed)
        h.offline = false
        h.store.refresh()
        await h.store.request?.value
        h.model.review(.enrol(1))
        h.model.cancel()
        h.model.deactivate()
        XCTAssertEqual(h.sessions, 0)
        XCTAssertTrue(h.sent.isEmpty)
    }

    func testEnrolPromptsAndIndexLagRequireSingleExplicitDispatch() async {
        for board: String? in [nil, "Demo-Board"] {
            let h = H(H.status([1, 3], serial: board))
            await h.open()
            var steps: [FingerPhase] = []
            h.onWait = { [unowned h] in steps.append(h.model.phase) }
            h.replies = [h.current, H.status([1, 3], seq: 11, stage: .place, serial: board),
                         H.status([1, 3], seq: 12, stage: .lift, serial: board),
                         H.status([1, 3], seq: 13, stage: .second, serial: board),
                         H.status([1, 3], seq: 14, stage: .enrolled(2), serial: board),
                         H.status([1, 2, 3], seq: 14, stage: .enrolled(2), serial: board)]
            h.model.review(.enrol(2))
            XCTAssertTrue(h.sent.isEmpty)
            h.model.confirm()
            h.model.confirm()
            await h.model.work?.value
            XCTAssertEqual(h.model.phase, .result(.enrolled))
            XCTAssertEqual(steps.suffix(4), [.place, .lift, .second, .verifying])
            XCTAssertTrue(h.sent == [.enrol(2)])
            XCTAssertEqual(h.store.snapshot?.fingers?.slots.count, 3)
        }
    }

    func testFullUnknownAndChangedSlotPreventEnrolment() async {
        for initial in [H.status([1, 2], cap: 2), H.status(cap: nil), H.status(seq: nil),
                        H.status(connected: false), H.status(paused: true)] {
            let h = H(initial)
            await h.open()
            await h.run(.enrol(1))
            XCTAssertTrue(h.sent.isEmpty)
        }
        for next in [H.status([1]), H.status(serial: "Different"), H.status(serial: nil)] {
            let h = H()
            await h.open()
            h.current = next
            await h.run(.enrol(1))
            XCTAssertTrue(h.sent.isEmpty)
        }
    }

    func testEnrolFailTimeoutWrongSlotAndDisconnectDoNotRetry() async {
        let cases: [(StatusSnapshot, FingerResult)] = [
            (H.status(seq: 11, stage: .failed), .failure),
            (H.status([1], seq: 10, stage: .enrolled(1)), .timeout),
            (H.status([1], seq: 11, stage: .enrolled(2)), .uncertain),
            (H.status(seq: 11, stage: .enrolled(1)), .timeout),
            (H.status(seq: 1), .uncertain), (H.status(connected: false), .disconnected),
        ]
        for (next, outcome) in cases {
            let h = H()
            await h.open()
            h.replies = [h.current, next]
            await h.run(.enrol(1))
            XCTAssertEqual(h.model.phase, .result(outcome))
            XCTAssertTrue(h.sent == [.enrol(1)])
        }
    }

    func testCancelDiscardsLateSuccessAndNeverReplays() async {
        let h = H()
        await h.open()
        h.onSend = { [unowned h] _ in
            h.model.cancel()
            h.current = H.status([1], seq: 11, stage: .enrolled(1))
        }
        await h.run(.enrol(1))
        XCTAssertEqual(h.model.phase, .result(.cancelled))
        XCTAssertTrue(h.sent == [.enrol(1)])
    }

    func testDeleteNeedsDestructiveConfirmationNewResultAndLaterIndex() async {
        let target = FingerSlot(id: 2, label: "Demo")
        let initial = H.status([2], labels: [2: "Demo"])
        var invalid = H.status(seq: 11)
        invalid.fingers = nil
        let cases: [(StatusSnapshot, StatusSnapshot, FingerResult)] = [
            (H.status([2], seq: 11, stage: .deleted(2)), H.status(seq: 11), .deleted),
            (H.status([2], seq: 11, stage: .deleted(2)), H.status([2], seq: 11), .timeout),
            (H.status(seq: 11, stage: .deleted(2)), invalid, .uncertain),
            (H.status(seq: 11, stage: .deleted(2)), H.status(seq: 9), .uncertain),
            (H.status(seq: 11, stage: .deleteFailed(2)), H.status(seq: 11), .failure),
            (H.status(seq: 10, stage: .deleted(2)), H.status(seq: 10), .timeout),
            (H.status(seq: 11, stage: .deleted(1)), H.status(seq: 11), .uncertain),
        ]
        for (event, index, outcome) in cases {
            let h = H(initial)
            await h.open()
            h.model.review(.delete(target))
            h.model.cancel()
            XCTAssertTrue(h.sent.isEmpty && h.sessions == 0)
            h.replies = [initial, event, index]
            await h.run(.delete(target))
            XCTAssertEqual(h.model.phase, .result(outcome))
            XCTAssertTrue(h.sent == [.delete(2)])
        }
    }
}
