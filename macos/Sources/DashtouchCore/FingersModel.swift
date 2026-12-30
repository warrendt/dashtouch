import Foundation
import Observation

enum FingerIntent: Equatable {
    case identify, enrol(Int), name(FingerSlot), delete(FingerSlot)

    var slot: Int? {
        switch self {
        case .identify: nil
        case .enrol(let id): id
        case .name(let row), .delete(let row): row.id
        }
    }

    func stillValid(in index: FingerInventory) -> Bool {
        switch self {
        case .identify: index.identify == .idle && !index.slots.isEmpty
        case .enrol(let id): index.freeSlot == id
        case .name(let row), .delete(let row): index.slots.contains(row)
        }
    }
}

enum FingerResult: Error, Equatable {
    case matched(FingerSlot), noMatch, expired, unpaired, responseTimeout, credentials
    case enrolled, deleted, renamed, cancelled, failure, timeout, disconnected, uncertain, changed
    case pauseFailed, pauseLost, releaseUnknown
}

enum FingerPhase: Equatable {
    case idle, review, starting, waiting, place, lift, second, verifying
    case editing, reviewName, saving, finishing, result(FingerResult)
}

@MainActor @Observable final class FingersModel {
    let store: StatusStore
    private let begin: @MainActor (Int) async throws -> any FingerSession
    let now: () -> ContinuousClock.Instant
    let wait: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private var delay: Task<Void, Error>?
    private(set) var work: Task<Void, Never>?
    private(set) var active = false
    private(set) var intent: FingerIntent?
    private(set) var phase: FingerPhase = .idle
    private var reviewed: StatusSnapshot?
    private var match: (slot: FingerSlot, origin: BoardIdentity, port: Int?)?
    var matchedSlot: FingerSlot? {
        guard let match, let snapshot = store.snapshot, snapshot.identity == match.origin,
              snapshot.originPort == match.port, index?.slots.contains(match.slot) == true else { return nil }
        return match.slot
    }
    var matchMessage: String? {
        matchedSlot.map { "Matched slot \($0.id): \($0.label ?? "Unnamed")" }
    }
    var identifyGuidance: String? {
        if !store.failed, store.snapshot?.unpaired == true { return PairingAdvice.message }
        return index?.identify == .unsupported ? "To use Identify, choose General → Check Status and switch to the built-in helper." : nil
    }
    private var abandoned = false
    private(set) var stopping = false
    private(set) var releaseUnconfirmed = false
    private(set) var identifyCleanupUnconfirmed = false
    private var name = ""
    private(set) var changedBoard = false
    var draft: String {
        get { name }
        set { if canEdit { name = newValue } }
    }
    var canEdit: Bool { active && phase == .editing && !stopping }
    var showingSheet: Bool { active && !abandoned && phase != .idle }
    var activity: String? {
        guard work != nil else { return nil }
        if phase == .finishing { return "Finishing…" }
        switch intent {
        case .identify: return "Identifying a finger…"
        case .enrol: return "Enrolling a finger…"
        case .delete: return "Deleting a finger…"
        case .name: return phase == .saving ? "Saving the name…" : "Editing a name…"
        case nil: return nil
        }
    }
    var proposedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var validName: Bool {
        guard case .name(let row) = intent else { return false }
        let value = proposedName
        return (1...64).contains(value.unicodeScalars.count) && value != row.label &&
            value.rangeOfCharacter(from: .controlCharacters) == nil
    }

    func startEditing(_ slot: FingerSlot) {
        name = slot.label ?? ""
        phase = .editing
    }

    func reviewName() {
        if canEdit && validName { phase = .reviewName }
    }

    func backToEditing() {
        if phase == .reviewName { phase = .editing }
    }

    func confirmName() {
        guard active, phase == .reviewName, validName else { return }
        phase = .saving
        delay?.cancel()
    }

    init(store: StatusStore, begin: @escaping @MainActor (Int) async throws -> any FingerSession,
         now: @escaping () -> ContinuousClock.Instant = { .now },
         wait: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.store = store
        self.begin = begin
        self.now = now
        self.wait = wait
    }

    var index: FingerInventory? {
        guard !store.failed, let snapshot = store.snapshot, snapshot.connected, !snapshot.portProblem else { return nil }
        return snapshot.fingers
    }

    var canManage: Bool {
        guard active, work == nil, phase == .idle, let snapshot = store.snapshot,
              let index, index.sequence != nil, snapshot.originPort != nil else { return false }
        return Self.ready(snapshot) && !snapshot.paused && !Self.enrolling(index.stage) && !index.identify.busy
    }

    private static func ready(_ snapshot: StatusSnapshot) -> Bool {
        snapshot.connected && !snapshot.portProblem && snapshot.identityProblem == nil &&
            snapshot.sensorReading.condition == .good
    }

    private static func enrolling(_ stage: FingerStage) -> Bool {
        switch stage {
        case .place, .lift, .second: true
        default: false
        }
    }

    func activate() {
        guard !active else { return }
        active = true
        store.refresh()
    }

    func deactivate() {
        match = nil
        active = false
        dismiss()
    }

    func dismiss() {
        abandoned = true
        cancel()
    }

    func resignActive() {
        if intent == .identify { dismiss() }
        if case .name = intent { dismiss() }
    }

    func review(_ target: FingerIntent) {
        guard canManage, let index, target.stillValid(in: index) else { return }
        match = nil
        abandoned = false
        intent = target
        reviewed = store.snapshot
        phase = .review
    }

    func cancel() {
        name = ""
        if work != nil {
            stopping = true
            phase = .finishing
            delay?.cancel()
        } else {
            reviewed = nil
            phase = .idle
            intent = nil
        }
    }

    func confirm() {
        guard active, work == nil, phase == .review, let intent, let reviewed,
              let port = reviewed.originPort else { return }
        phase = .starting
        stopping = false
        abandoned = false
        changedBoard = false
        releaseUnconfirmed = false
        work = Task {
            let result: FingerResult
            do {
                try checkActive()
                let session = try await begin(port)
                try checkActive()
                let current = try await read(session)
                guard !current.paused, let inventory = current.fingers, let sequence = inventory.sequence,
                      let original = reviewed.fingers?.sequence, sequence >= original,
                      !Self.enrolling(inventory.stage), !inventory.identify.busy, intent.stillValid(in: inventory) else {
                    throw FingerResult.changed
                }
                result = try await run(intent, session: session, baseline: inventory)
            } catch let reason as FingerResult { result = reason }
            catch { result = .uncertain }
            finish(result)
        }
    }

    private func finish(_ result: FingerResult) {
        work = nil
        if case .matched(let row) = result, active, !abandoned, !stopping, let reviewed {
            match = (row, reviewed.identity, reviewed.originPort)
            abandoned = true // Reveal the highlighted row rather than covering it with a sheet.
        }
        reviewed = nil
        name = ""
        if active && !abandoned { phase = .result(releaseUnconfirmed ? .releaseUnknown : stopping ? .cancelled : result) }
        else { phase = .idle; intent = nil }
        stopping = false
        if result != .enrolled && result != .deleted && result != .renamed { store.refresh() }
    }

    func checkActive() throws {
        guard active, !stopping else { throw FingerResult.cancelled }
    }

    func sleep(_ duration: Duration) async throws {
        try checkActive()
        let task = Task { try await wait(duration) }
        delay = task
        defer { delay = nil }
        do { try await task.value }
        catch { if phase != .saving { throw error } }
        try checkActive()
    }

    func read(_ session: any FingerSession) async throws -> StatusSnapshot {
        try checkActive()
        let snapshot = try await session.status()
        guard let reviewed, snapshot.boardSerial == reviewed.boardSerial,
              snapshot.originPort == reviewed.originPort, !snapshot.portProblem,
              snapshot.identityProblem == nil else {
            changedBoard = true
            throw FingerResult.changed
        }
        try checkActive()
        guard snapshot.connected else { throw FingerResult.disconnected }
        guard Self.ready(snapshot) else { throw FingerResult.changed }
        guard let index = snapshot.fingers, let sequence = index.sequence,
              let original = reviewed.fingers?.sequence, sequence >= original else { throw FingerResult.uncertain }
        store.accept(snapshot)
        return snapshot
    }

    private func run(_ target: FingerIntent, session: any FingerSession,
                     baseline: FingerInventory) async throws -> FingerResult {
        guard var sequence = baseline.sequence else { throw FingerResult.uncertain }
        let enrolling: Bool
        switch target {
        case .identify:
            return await identify(session, sequence: sequence)
        case .name(let slot):
            let lease = PauseLease(session: session, owner: self, slot: slot)
            let outcome: FingerResult
            do { outcome = try await lease.edit() }
            catch let reason as FingerResult { outcome = reason }
            catch { outcome = .pauseFailed }
            phase = .finishing
            name = ""
            releaseUnconfirmed = !(await lease.release())
            return outcome
        case .enrol(let slot):
            enrolling = true
            try await session.send(.enrol(slot))
        case .delete(let row):
            enrolling = false
            try await session.send(.delete(row.id))
        }

        guard let slot = target.slot else { throw FingerResult.changed }
        let deadline = now().advanced(by: .seconds(enrolling ? 45 : 10))
        var acknowledged = false
        while now() < deadline {
            try await sleep(.milliseconds(400))
            let snapshot = try await read(session)
            guard now() < deadline else { break }
            guard let inventory = snapshot.fingers, let next = inventory.sequence,
                  next >= sequence else { throw FingerResult.uncertain }

            // The board's INDEX_OK arrives separately, without incrementing
            // event_seq. Always require a GET *after* the matching result.
            if acknowledged {
                if next > sequence && inventory.stage != .idle { throw FingerResult.uncertain }
                let occupied = inventory.slots.contains { $0.id == slot }
                if occupied == enrolling { return enrolling ? .enrolled : .deleted }
            }
            guard next > sequence else { continue }
            sequence = next
            switch (enrolling, inventory.stage) {
            case (true, .place): phase = .place
            case (true, .lift): phase = .lift
            case (true, .second): phase = .second
            case (true, .failed): throw FingerResult.failure
            case (false, .deleteFailed(slot)): throw FingerResult.failure
            case (true, .enrolled(slot)), (false, .deleted(slot)):
                acknowledged = true
                phase = .verifying
            case (_, .idle): break
            default: throw FingerResult.uncertain
            }
        }
        return .timeout
    }

    private func identify(_ session: any FingerSession, sequence: Int) async -> FingerResult {
        identifyCleanupUnconfirmed = false
        let id = UUID()
        let deadline = now().advanced(by: .seconds(25))
        // A status request can straddle the deadline. Withdraw the prompt even
        // while the pinned request drains, without racing a second cancel.
        let expiry = Task {
            do { try await Task.sleep(for: .seconds(25)) } catch { return }
            if phase == .waiting { phase = .finishing }
        }
        let result: FingerResult
        do {
            try await session.send(.identify(.start, id))
            result = try await pollIdentify(session, id: id, sequence: sequence, deadline: deadline)
        } catch let reason as FingerResult { result = reason }
        catch { result = .uncertain }
        expiry.cancel()
        phase = .finishing
        // Even an ambiguous start may have reached the helper. Only ever
        // release our own ID, on this same session, after start has returned.
        do { try await session.send(.identify(.cancel, id)) }
        catch { identifyCleanupUnconfirmed = true }
        return result
    }

    private func pollIdentify(_ session: any FingerSession, id: UUID, sequence: Int,
                              deadline: ContinuousClock.Instant) async throws -> FingerResult {
        var previous = sequence
        while now() < deadline {
            let status = try await read(session)
            guard now() < deadline else { break }
            guard !status.paused, let inventory = status.fingers, !Self.enrolling(inventory.stage),
                  let next = inventory.sequence, next >= previous else { return .changed }
            previous = next
            switch inventory.identify {
            case .waiting(id):
                // Earlier helpers record the failed signature but never end the wait.
                if status.unpaired { return .unpaired }
                phase = .waiting
                try await sleep(min(.milliseconds(400), now().duration(to: deadline)))
            case .matched(id, let slot):
                guard let row = inventory.slots.first(where: { $0.id == slot }) else { return .changed }
                return .matched(row)
            case .noMatch(id): return .noMatch
            case .unpaired(id): return .unpaired
            case .timeout(id): return .responseTimeout
            case .credentials(id): return .credentials
            case .idle: return .expired
            default: return .changed
            }
        }
        return .timeout
    }
}
