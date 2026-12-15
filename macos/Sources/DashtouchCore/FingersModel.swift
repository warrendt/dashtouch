import Foundation
import Observation

enum FingerIntent: Equatable {
    case enrol(Int), name(FingerSlot), delete(FingerSlot)

    var slot: Int {
        switch self {
        case .enrol(let id): id
        case .name(let row), .delete(let row): row.id
        }
    }

    func stillValid(in index: FingerInventory) -> Bool {
        switch self {
        case .enrol(let id): index.freeSlot == id
        case .name(let row), .delete(let row): index.slots.contains(row)
        }
    }
}

enum FingerResult: Error, Equatable {
    case enrolled, deleted, renamed, cancelled, failure, timeout, disconnected, uncertain, changed
    case pauseFailed, pauseLost, releaseUnknown
}

enum FingerPhase: Equatable {
    case idle, review, starting, place, lift, second, verifying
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
    private var abandoned = false
    private(set) var stopping = false
    private(set) var releaseUnconfirmed = false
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
        return Self.ready(snapshot) && !snapshot.paused && !Self.enrolling(index.stage)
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
        active = false
        dismiss()
    }

    func dismiss() {
        abandoned = true
        cancel()
    }

    func resignActive() {
        if case .name = intent { dismiss() }
    }

    func review(_ target: FingerIntent) {
        guard canManage, let index, target.stillValid(in: index) else { return }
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
                      !Self.enrolling(inventory.stage), intent.stillValid(in: inventory) else {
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
                let occupied = inventory.slots.contains { $0.id == target.slot }
                if occupied == enrolling { return enrolling ? .enrolled : .deleted }
            }
            guard next > sequence else { continue }
            sequence = next
            switch (enrolling, inventory.stage) {
            case (true, .place): phase = .place
            case (true, .lift): phase = .lift
            case (true, .second): phase = .second
            case (true, .failed): throw FingerResult.failure
            case (false, .deleteFailed(target.slot)): throw FingerResult.failure
            case (true, .enrolled(target.slot)), (false, .deleted(target.slot)):
                acknowledged = true
                phase = .verifying
            case (_, .idle): break
            default: throw FingerResult.uncertain
            }
        }
        return .timeout
    }
}
