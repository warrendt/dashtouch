import ServiceManagement

/// Never cache a launch-time rejection or reuse a previous successful check.
@MainActor final class VerifiedLoginItem: MainAppLoginItem {
    private let item: any MainAppLoginItem
    private let trust: HelperTrust

    init(item: any MainAppLoginItem, trust: HelperTrust) {
        self.item = item
        self.trust = trust
    }

    func status() -> AppLoginState {
        guard (try? trust.verifiedHostTeam()) != nil else { return .untrusted }
        return item.status()
    }

    func register() throws {
        _ = try trust.verifiedHostTeam()
        try item.register()
    }

    func unregister() throws {
        _ = try trust.verifiedHostTeam()
        try item.unregister()
    }
}

@MainActor final class MainAppLoginService: MainAppLoginItem {
    private init() {}

    static func live() -> VerifiedLoginItem {
        VerifiedLoginItem(item: MainAppLoginService(), trust: .bundled())
    }

    private var item: SMAppService { SMAppService.mainApp }

    func status() -> AppLoginState {
        switch item.status {
        case .enabled: .on
        case .notRegistered: .off
        case .requiresApproval: .approval
        case .notFound: .notFound
        @unknown default: .unexpected
        }
    }

    func register() throws { try item.register() }
    func unregister() throws { try item.unregister() }
}
