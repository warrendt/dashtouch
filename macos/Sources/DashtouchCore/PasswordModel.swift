import SwiftUI

@MainActor @Observable final class PasswordModel {
    private let resolve: @Sendable (BoardAccount?) async -> BoardIdentity
    private let writer: any KeychainWriting
    private let refresh: () -> Void
    private let now: () -> ContinuousClock.Instant
    private var expires: ContinuousClock.Instant?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private(set) var work: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pending: Data?
    private var entry = ""
    private(set) var editorID = UUID()
    private(set) var active = false
    private(set) var identity: BoardIdentity?
    private(set) var confirmation: BoardAccount?
    private(set) var result: WriteOutcome?
    private var validating = false
    private var writing = false

    init(resolve: @escaping @Sendable (BoardAccount?) async -> BoardIdentity,
         writer: any KeychainWriting, refresh: @escaping () -> Void,
         now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.resolve = resolve
        self.writer = writer
        self.refresh = refresh
        self.now = now
    }

    var account: BoardAccount? { try? identity?.get() }
    var saving: Bool { validating || writing }
    var isEmpty: Bool { entry.isEmpty }
    var canEdit: Bool { active && account != nil && confirmation == nil && !saving }
    var valid: Bool { PasswordRules.accepts(entry.utf8) }
    var canReview: Bool { canEdit && valid }

    var editor: Binding<String> {
        let id = editorID
        return Binding(get: { self.editorID == id ? self.entry : "" }, set: { value in
            guard self.editorID == id, self.canEdit else { return }
            self.result = nil
            self.entry = value
        })
    }

    func activate() {
        guard !active else { return }
        active = true
        recheck()
    }

    func recheck() {
        guard active, !saving else { return }
        reset()
        let ticket = generation
        work = Task { [weak self, resolve] in
            let answer = await resolve(nil)
            guard let self, ticket == generation, !Task.isCancelled else { return }
            identity = answer
            if account != nil { scheduleExpiry() }
        }
    }

    private func scheduleExpiry() {
        expires = now().advanced(by: .seconds(60))
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            self?.expireIfNeeded()
        }
    }

    func expireIfNeeded() {
        if let expires, now() >= expires { reset(blocked: .expired) }
    }

    func observe(_ reading: BoardIdentity) {
        guard active, let account else { return }
        switch reading {
        // The helper can fail its follow-up refresh after Keychain has already
        // returned. Revoke authority without making a completed write look lost.
        case .failure(let reason): reset(blocked: reason, keepReceipt: true)
        case .success(let next) where next != account: reset(blocked: .changed)
        default: break
        }
    }

    func review() {
        expireIfNeeded()
        guard canReview else { return }
        confirmation = account
    }

    func cancel() {
        guard !saving else { return }
        confirmation = nil
        clearEditor()
        result = .cancelled
    }

    func deactivate() {
        guard active else { return }
        active = false
        reset()
    }

    private func clearEditor() {
        entry = ""
        editorID = UUID()
    }

    private func reset(blocked reason: BoardProblem? = nil, keepReceipt: Bool = false) {
        generation += 1
        work?.cancel()
        expiry?.cancel()
        expires = nil
        confirmation = nil
        if !keepReceipt { result = nil }
        identity = reason.map { .failure($0) }
        clearEditor()
        if let range = pending?.indices { pending?.resetBytes(in: range) }
        pending = nil
        validating = false
    }

    func confirm() {
        expireIfNeeded()
        guard let confirmed = confirmation, active, account == confirmed, valid, !saving else { return }
        confirmation = nil
        pending = Data(entry.utf8)
        clearEditor()
        validating = true
        let ticket = generation
        work = Task { [weak self, resolve] in
            let answer = await resolve(confirmed)
            guard let self, ticket == generation, !Task.isCancelled else { return }
            observe(answer)
            expireIfNeeded()
            guard ticket == generation, account == confirmed else { return }
            await dispatch(confirmed, ticket: ticket)
        }
    }

    private func dispatch(_ account: BoardAccount, ticket: Int) async {
        guard var bytes = pending else { return }
        pending = nil
        writing = true
        validating = false
        let outcome = await writer.write(bytes, for: account)
        bytes.resetBytes(in: bytes.indices)
        // A system prompt can outlive the pane. Keep the lock until the call
        // returns, but never present its result to a later editing session.
        writing = false
        guard generation == ticket, !Task.isCancelled else {
            if active && identity == nil { recheck() }
            return
        }
        result = outcome
        refresh()
    }
}
