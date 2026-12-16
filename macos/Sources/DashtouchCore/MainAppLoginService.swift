import ServiceManagement

/// Only the verified app's composition root can supply the real login item.
/// Reading it is deferred to an explicit status check or confirmation.
@MainActor final class MainAppLoginService: MainAppLoginItem {
    private init() {}

    static func live() -> MainAppLoginService? {
        guard (try? HelperTrust.verifiedHostTeam()) != nil else { return nil }
        return MainAppLoginService()
    }

    private var item: SMAppService { SMAppService.mainApp }

    func status() -> AppLoginState {
        switch item.status {
        case .enabled: .on
        case .notRegistered: .off
        case .requiresApproval: .approval
        case .notFound: .unavailable
        @unknown default: .unavailable
        }
    }

    func register() throws { try item.register() }
    func unregister() throws { try item.unregister() }
}
