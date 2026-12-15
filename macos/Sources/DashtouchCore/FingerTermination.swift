@MainActor final class FingerTermination {
    private let wait: @MainActor (Duration) async throws -> Void
    private var deadline: Task<Void, Never>?
    private var pending: (@MainActor () -> Void)?
    private var replied = false

    init(wait: (@MainActor (Duration) async throws -> Void)? = nil) {
        self.wait = wait ?? { try await Task.sleep(for: $0) }
    }

    func deferQuit(for model: FingersModel, reply: @escaping @MainActor () -> Void) -> Bool {
        model.deactivate()
        if pending != nil { return true }
        guard !replied, let work = model.work else { return false }
        pending = reply

        // A task group would wait for the losing operation even after timeout.
        // Leave the model's serial release running; only retire our reply.
        deadline = Task {
            try? await wait(.seconds(8))
            finish()
        }
        Task { [weak self] in
            await work.value
            self?.finish()
        }
        return true
    }

    private func finish() {
        guard let reply = pending else { return }
        pending = nil
        replied = true
        deadline?.cancel()
        deadline = nil
        reply()
    }
}
