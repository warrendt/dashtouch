import Foundation
import Observation

// Menu-app registration is deliberately separate from the Python helper.
enum AppLoginState: Equatable {
    case unchecked, off, on, approval, unavailable, untrusted, notFound, unexpected
}

@MainActor protocol MainAppLoginItem: AnyObject {
    func status() -> AppLoginState
    func register() throws
    func unregister() throws
}

enum StartupChange: Equatable {
    case helper(enable: Bool, reviewed: StartupSnapshot)
    case application(enable: Bool)

    var enabling: Bool {
        switch self {
        case .helper(let enable, _), .application(let enable): enable
        }
    }

    var title: String {
        switch self {
        case .helper(_, let state) where state.owner == .checkout: "Switch to the built-in helper?"
        case .helper(false, let state) where state.nextLogin == .off: "Unload the helper?"
        case .helper(true, let state) where state.nextLogin == .on: "Repair helper startup?"
        case .helper(true, _): "Start the helper at login?"
        case .helper(false, _): "Turn off helper startup?"
        case .application(true): "Open Dashtouch at login?"
        case .application(false): "Stop opening Dashtouch at login?"
        }
    }

    var action: String {
        switch self {
        case .helper(_, let state) where state.owner == .checkout: "Switch"
        case .helper(true, let state) where state.nextLogin == .on: "Repair"
        case .helper(false, let state) where state.nextLogin == .off: "Unload"
        default: enabling ? "Enable" : "Turn Off"
        }
    }

    var impact: String {
        switch self {
        case .helper(_, let state) where state.owner == .checkout:
            return "Restart the helper now and use the built-in helper at login. Fingerprint unlock will pause briefly. Your Keychain items and any pinned serial port will be kept."
        case .helper(let enable, let state):
            let now = state.runtime == .unloaded ? "Start the helper now" : "Restart the helper now"
            let stop = state.nextLogin == .on ? "Stop the helper if loaded and remove its login file." :
                "Unload the registered helper. There’s no login file to remove."
            let effect = enable ? "\(now) and install its login file." :
                "\(stop) Fingerprint unlock will be unavailable until the helper runs again."
            return effect + (state.pinned ? " The pinned serial port will be kept." : "")
        case .application: return "Only the menu app will change. The helper keeps its own login setting."
        }
    }
}

enum StartupResult: Equatable {
    case switched, switchReconciled, switchFailed
    case enabled, disabled, changed, unavailable, partial, unverified, appChanged, appFailed, appApproval

    var message: String {
        switch self {
        case .switched: "Built-in helper running. Startup is on."
        case .switchReconciled: "The switch reported an error. The built-in helper is now running and set to start at login. Check the board connection."
        case .switchFailed: "Couldn’t verify the switch. Check Status and review the helper and login settings before making another change."
        case .enabled: "Helper running. Startup is on."
        case .disabled: "Helper unloaded. Startup is off."
        case .changed: "Startup changed since review. Check the new status before trying again."
        case .unavailable: "Couldn’t inspect startup. Check the local helper installation."
        case .partial: "The change didn’t finish. Check both states before trying again."
        case .unverified: "Couldn’t verify the change. Check Status before trying again."
        case .appChanged: "Menu app preference verified."
        case .appApproval: "The login item is waiting for your approval."
        case .appFailed: "Couldn’t verify the menu app preference. Check Login Items."
        }
    }

    var success: Bool { self == .enabled || self == .disabled || self == .appChanged || self == .switched }
}

@MainActor @Observable final class AutostartModel {
    private let service: (any AutostartService)?
    private let application: (any MainAppLoginItem)?
    private(set) var snapshot: StartupSnapshot?
    private(set) var preview: StartupChange?
    private(set) var result: StartupResult?
    private(set) var checking = false
    private(set) var applying = false
    private(set) var appState: AppLoginState = .unchecked
    @ObservationIgnored private(set) var work: Task<Void, Never>?
    @ObservationIgnored var afterChange: () -> Void = {}
    @ObservationIgnored private var generation = 0
    private var requestedOn = false

    init(service: (any AutostartService)? = nil, application: (any MainAppLoginItem)? = nil) {
        self.service = service
        self.application = application
    }

    var busy: Bool { checking || applying }
    var appEnabled: Bool { appState == .on }
    var appAvailable: Bool { application != nil && (appState == .on || appState == .off) }
    var canRegister: Bool { application != nil && appState == .notFound }

    private func allowsApplicationChange(enable: Bool) -> Bool {
        (appAvailable && enable != appEnabled) || (enable && canRegister)
    }
    var runtimeReading: Reading {
        let value: (String, Condition) = switch snapshot?.runtime {
        case .running: ("Loaded and running", .good)
        case .loaded: ("Loaded, not running", .warning)
        case .unloaded: ("Not loaded", .neutral)
        case .unknown: ("Unknown", .warning)
        case nil: ("Not checked", .neutral)
        }
        return Reading(name: "Helper now", value: value.0, condition: value.1)
    }

    func loginReading(hint: Bool?) -> Reading {
        let value: (String, Condition) = switch snapshot?.nextLogin {
        case .on: ("On at login", .good)
        case .off: ("Off at login", .neutral)
        case .unknown: ("Unknown", .warning)
        case nil where result == .unavailable || result == .unverified || result == .switchFailed: ("Unknown", .warning)
        case nil where hint == true: ("Plist present", .neutral)
        case nil where hint == false: ("No plist", .neutral)
        case nil: ("Not checked", .neutral)
        }
        return Reading(name: "Next login", value: value.0, condition: value.1)
    }

    var repair: Bool? {
        guard let snapshot, canChange else { return nil }
        if snapshot.nextLogin == .on && snapshot.runtime != .running { return true }
        if snapshot.nextLogin == .off && snapshot.runtime != .unloaded { return false }
        return nil
    }

    var resultText: String? {
        guard result == .partial, let snapshot else { return result?.message }
        switch (snapshot.runtime, snapshot.nextLogin) {
        case (.unloaded, .on):
            return requestedOn ? "Login file saved, but the helper isn’t loaded. Choose Repair to start it." :
                "The helper is unloaded, but its login file remains. Check Status, then turn startup off again."
        case (.loaded, .on): return "Startup is on, but the job isn’t running. Check Status again."
        case (.running, .off), (.loaded, .off): return "The job is still loaded without a login file. Choose Unload to stop it."
        default: return StartupResult.partial.message
        }
    }
    private var ready: Bool {
        guard let snapshot, !busy, preview == nil else { return false }
        return snapshot.runtime != .unknown && snapshot.nextLogin != .unknown
    }
    var canChange: Bool { ready && (snapshot?.owner == .bundled || snapshot?.owner == HelperOwner.none) }
    var canSwitch: Bool { ready && snapshot?.owner == .checkout }

    // Called by the explicit button only. Passive HTTP health is not a job inspection.
    func check() {
        guard !busy, preview == nil else { return }
        appState = application?.status() ?? .unavailable
        guard let service else { return }
        checking = true
        result = nil
        work = Task {
            snapshot = try? await service.inspect()
            checking = false
            if snapshot == nil { result = .unavailable }
        }
    }

    func review(enable: Bool) {
        guard canChange, let snapshot else { return }
        preview = .helper(enable: enable, reviewed: snapshot)
    }

    func reviewSwitch() {
        guard canSwitch, let snapshot else { return }
        preview = .helper(enable: true, reviewed: snapshot)
    }

    func reviewApplication(enable: Bool) {
        guard !busy, preview == nil, allowsApplicationChange(enable: enable) else { return }
        preview = .application(enable: enable)
    }

    func dismiss() {
        preview = nil
        generation += 1
    }

    func confirm() {
        guard let change = preview, !busy else { return }
        preview = nil
        result = nil
        applying = true
        let ticket = generation
        work = Task {
            defer { applying = false }
            guard generation == ticket else { return }
            switch change {
            case .helper(let enable, let reviewed):
                guard let service else { result = .unavailable; return }
                requestedOn = enable
                snapshot = try? await service.inspect()
                guard generation == ticket else { return }
                guard snapshot == reviewed else {
                    result = snapshot == nil ? .unavailable : .changed
                    return
                }
                // Once dispatched, always reconcile both facts, even on failure.
                let switching = reviewed.owner == .checkout
                let accepted: Bool
                if switching { accepted = (try? await service.switchAgent(revision: reviewed.revision)) == true }
                else { accepted = (try? await service.apply(enabled: enable, revision: reviewed.revision)) == true }
                snapshot = try? await service.inspect()
                afterChange()
                if switching {
                    let running = snapshot?.owner == .bundled && snapshot?.runtime == .running &&
                        snapshot?.nextLogin == .on && snapshot?.pinned == reviewed.pinned
                    result = running ? (accepted ? .switched : .switchReconciled) : .switchFailed
                    return
                }
                guard let observed = snapshot, observed.runtime != .unknown, observed.nextLogin != .unknown else {
                    result = .unverified
                    return
                }
                let complete = observed.owner == (enable ? .bundled : .none) && observed.runtime == (enable ? .running : .unloaded) &&
                    observed.nextLogin == (enable ? .on : .off) && observed.pinned == reviewed.pinned
                result = accepted && complete ? (enable ? .enabled : .disabled) : .partial
            case .application(let enable):
                guard let application else { return }
                let current = application.status()
                guard current == appState, allowsApplicationChange(enable: enable) else {
                    appState = current
                    result = .changed
                    return
                }
                var accepted = false
                do {
                    if enable { try application.register() } else { try application.unregister() }
                    accepted = true
                } catch { /* Always read back; macOS may require approval. */ }
                appState = application.status()
                if appState == .approval { result = .appApproval }
                else { result = accepted && appState == (enable ? .on : .off) ? .appChanged : .appFailed }
            }
        }
    }
}
