import Foundation
import Observation

@MainActor @Observable
final class StatusStore {
    static let pollSeconds = 2
    let startup: AutostartModel
    let deviceClient: StatusClient?
    var deviceBusy = false
    private(set) var snapshot: StatusSnapshot?
    private(set) var lastSuccess: Date?
    private(set) var isRefreshing = false
    private(set) var failed = false
    private(set) var invalidStatus = false

    private let fetch: @Sendable () async throws -> StatusSnapshot
    private let now: @MainActor () -> Date
    private let wait: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private(set) var request: Task<Void, Never>?
    @ObservationIgnored private(set) var polling: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var tickRequest = false
    @ObservationIgnored private var stopped = false
    // Shared reads can revoke a destination but never grant write authority.
    @ObservationIgnored var onIdentity: ((BoardIdentity) -> Void)?

    init(startup: AutostartModel = AutostartModel(), deviceClient: StatusClient? = nil,
         fetch: @escaping @Sendable () async throws -> StatusSnapshot,
         now: @escaping @MainActor () -> Date = { Date() },
         wait: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.startup = startup
        self.deviceClient = deviceClient
        self.fetch = fetch
        self.now = now
        self.wait = wait
        startup.afterChange = { [weak self] in self?.refresh() }
    }

    func refresh() { startRequest(fromTick: false) }

    // A verified operation read supersedes any older menu request in flight.
    func accept(_ reading: StatusSnapshot) {
        guard !stopped else { return }
        cancelRequest()
        snapshot = reading
        lastSuccess = now()
        failed = false
        invalidStatus = false
        onIdentity?(reading.identity)
    }

    private func startRequest(fromTick: Bool) {
        guard !stopped else { return }
        if request != nil {
            // A manual refresh can join a tick just before a menu command
            // closes the menu. That read now belongs to both surfaces.
            if !fromTick { tickRequest = false }
            return
        }
        tickRequest = fromTick
        isRefreshing = true
        request = Task { [weak self, fetch, generation] in
            guard !Task.isCancelled else { return }
            let result: StatusSnapshot?
            let invalid: Bool
            do { result = try await fetch(); invalid = false }
            catch { result = nil; invalid = error is HelperResponseError }
            guard let self, self.generation == generation else { return }
            self.invalidStatus = invalid
            if let result {
                self.snapshot = result
                self.lastSuccess = self.now()
            }
            self.failed = result == nil
            self.onIdentity?(result?.identity ?? .failure(.unavailable))
            self.request = nil
            self.tickRequest = false
            self.isRefreshing = false
        }
    }

    func setMenuOpen(_ open: Bool) {
        guard open else {
            polling?.cancel()
            polling = nil
            // Launch and explicit Refresh still update the closed menu's icon.
            if tickRequest { cancelRequest() }
            return
        }
        guard !stopped, polling == nil else { return }
        refresh()
        polling = Task { [weak self, wait] in
            while !Task.isCancelled {
                do { try await wait(.seconds(Self.pollSeconds)) } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.startRequest(fromTick: true)
            }
        }
    }

    func stop() {
        stopped = true
        polling?.cancel()
        polling = nil
        cancelRequest()
    }

    private func cancelRequest() {
        generation += 1
        request?.cancel()
        request = nil
        isRefreshing = false
    }
}
