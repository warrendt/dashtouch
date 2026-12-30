import AppKit
import XCTest
@testable import DashtouchCore

@MainActor final class FakeAgent: AutostartService {
    enum Call: Equatable { case inspect, enable, disable, switchAgent }
    private(set) var calls: [Call] = []
    private(set) var fileWrites = 0
    var state: StartupSnapshot
    var onInspect: (() async throws -> Void)?
    var onApply: ((Bool) async throws -> Bool)?

    init(_ runtime: HelperRuntime, _ next: NextLogin, pinned: Bool = false, owner: HelperOwner = .bundled) {
        state = StartupSnapshot(runtime: runtime, nextLogin: next, pinned: pinned,
                                revision: String(repeating: "a", count: 64), owner: owner)
    }

    func inspect() async throws -> StartupSnapshot {
        calls.append(.inspect)
        try await onInspect?()
        return state
    }

    func apply(enabled: Bool, revision: String) async throws -> Bool {
        XCTAssertTrue(state.revision == revision)
        calls.append(enabled ? .enable : .disable)
        fileWrites += 1
        if let onApply { return try await onApply(enabled) }
        state = StartupSnapshot(runtime: enabled ? .running : .unloaded, nextLogin: enabled ? .on : .off,
                                pinned: state.pinned, revision: String(repeating: "b", count: 64),
                                owner: enabled ? .bundled : .none)
        return true
    }

    func switchAgent(revision: String) async throws -> Bool {
        XCTAssertEqual(revision, state.revision)
        calls.append(.switchAgent)
        fileWrites += 1
        if let onApply { return try await onApply(true) }
        state = FakeAgent(.running, .on, pinned: state.pinned).state
        return true
    }

    func simulateLogin() {
        state = StartupSnapshot(runtime: state.nextLogin == .on ? .running : .unloaded,
                                nextLogin: state.nextLogin, pinned: state.pinned, revision: state.revision, owner: state.owner)
    }
}

@MainActor final class FakeMenuLogin: MainAppLoginItem {
    var observed: AppLoginState = .off
    var failure = false
    var needsApproval = false
    var operations = 0
    var mutations = 0
    func status() -> AppLoginState { operations += 1; return observed }
    func register() throws {
        operations += 1
        mutations += 1
        if failure { throw CancellationError() }
        observed = needsApproval ? .approval : .on
    }
    func unregister() throws { operations += 1; mutations += 1; observed = .off }
}

@MainActor final class AutostartTests: XCTestCase {
    func testCheckoutSwitchRequiresConfirmationAndReconcilesOnce() async {
        for scenario in ["success", "cancel", "stale", "throw", "rejected", "owner", "pin", "loaded", "off", "unknown"] {
            let agent = FakeAgent(.running, .on, pinned: true, owner: .checkout)
            let model = AutostartModel(service: agent)
            model.check()
            await model.work?.value
            XCTAssertFalse(model.canChange)
            model.review(enable: false)
            XCTAssertNil(model.preview)
            model.reviewSwitch()
            XCTAssertTrue(model.preview?.impact.contains("Keychain") == true)
            if scenario == "cancel" { model.dismiss() }
            if scenario == "stale" {
                agent.state = StartupSnapshot(runtime: .running, nextLogin: .on, pinned: true,
                                              revision: String(repeating: "c", count: 64), owner: .checkout)
            }
            if scenario != "success" {
                agent.onApply = { [unowned agent] _ in
                    agent.state = FakeAgent(scenario == "loaded" ? .loaded : .running,
                                            scenario == "off" ? .off : (scenario == "unknown" ? .unknown : .on),
                                            pinned: scenario != "pin", owner: scenario == "owner" ? .checkout : .bundled).state
                    if scenario == "throw" { throw CancellationError() }
                    return scenario != "rejected"
                }
            }
            model.confirm()
            model.confirm()
            await model.work?.value
            if scenario == "cancel" { XCTAssertEqual(agent.calls, [.inspect]); continue }
            if scenario == "stale" {
                XCTAssertEqual(model.result, .changed)
                XCTAssertEqual(agent.calls, [.inspect, .inspect]); continue
            }
            XCTAssertEqual(agent.calls, [.inspect, .inspect, .switchAgent, .inspect])
            XCTAssertEqual(model.snapshot, agent.state)
            let expected: StartupResult = switch scenario {
            case "success": .switched
            case "throw", "rejected": .switchReconciled
            default: .switchFailed
            }
            XCTAssertEqual(model.result, expected, scenario)
            if scenario == "success" {
                XCTAssertEqual(model.runtimeReading.value, "Loaded and running")
                XCTAssertEqual(model.loginReading(hint: nil).value, "On at login")
                XCTAssertTrue(model.canChange)
            }
        }
    }

    func testForeignAndUncertainJobsCannotChange() async {
        for agent in [FakeAgent(.running, .on, owner: .foreign), FakeAgent(.running, .unknown, owner: .checkout),
                      FakeAgent(.unknown, .on, owner: .checkout)] {
            let model = AutostartModel(service: agent)
            model.check()
            await model.work?.value
            model.reviewSwitch()
            model.review(enable: false)
            model.confirm()
            await model.work?.value
            XCTAssertEqual(agent.calls, [.inspect])
            XCTAssertNil(model.repair)
        }
    }

    func testMenuFifthRowIsAPresenceHintUntilExplicitInspection() async throws {
        let service = FakeAgent(.loaded, .off)
        let model = AutostartModel(service: service)
        let store = StatusStore(startup: model, fetch: { throw URLError(.timedOut) })
        let body = #"{"connected":true,"sensor":"ok","paused":false,"fp_swap_reboot_required":false,"health":[{"id":"autostart","state":"ok","ok":null}]}"#
        let hint = try StatusClient.decode(Data(body.utf8))
        store.accept(hint)
        XCTAssertEqual(store.reading.rows.count, 5)
        XCTAssertEqual(store.reading.rows.last?.value, "Plist present")
        store.refresh()
        await store.request?.value
        XCTAssertEqual(store.reading.rows.last?.value, "Not checked")
        XCTAssertTrue(service.calls.isEmpty)
        model.check()
        await model.work?.value
        store.accept(hint)
        XCTAssertEqual(store.reading.rows.last?.value, "Off at login")
        XCTAssertEqual(service.calls, [.inspect])
    }

    func testClosingOrLeavingGeneralDiscardsPreviewWithoutApplying() async {
        _ = NSApplication.shared
        let service = FakeAgent(.running, .on)
        let model = AutostartModel(service: service)
        let store = StatusStore(startup: model, fetch: { Fixtures.snapshot() })
        let settings = SettingsWindow(store: store, version: .current, password: PasswordFixture.model(),
                                      fingers: FingerHarness.inert(store))
        model.check()
        await model.work?.value
        model.review(enable: false)
        settings.select(.about)
        XCTAssertNil(model.preview)
        settings.select(.general)
        model.review(enable: false)
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: settings.window)
        XCTAssertNil(model.preview)
        XCTAssertFalse(settings.window.isVisible)
        XCTAssertEqual(service.calls, [.inspect])
    }

    func testPassiveLaunchSettingsMenuPollingAndRefreshNeverCallServicesOrWriteFiles() async {
        _ = NSApplication.shared
        let agent = FakeAgent(.running, .on)
        let login = FakeMenuLogin()
        let model = AutostartModel(service: agent, application: login)
        let store = StatusStore(startup: model, fetch: { Fixtures.snapshot() }, wait: { _ in await Task.yield() })
        store.refresh()
        await store.request?.value
        let window = SettingsWindow(store: store, version: .current, password: PasswordFixture.model(),
                                    fingers: FingerHarness.inert(store))
        window.select(.general)
        window.window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertFalse(window.window.isVisible)
        let menu = StatusMenu(read: { store.reading }, visibility: store.setMenuOpen,
                              perform: { _ in store.refresh() }, copy: { _ in XCTFail() })
        menu.menuNeedsUpdate(menu.menu)
        menu.menuWillOpen(menu.menu)
        for _ in 0..<20 { await Task.yield() }
        menu.menuDidClose(menu.menu)
        store.refresh()
        await store.request?.value
        model.review(enable: true)
        model.confirm()
        XCTAssertNil(model.snapshot)
        XCTAssertTrue(agent.calls.isEmpty)
        XCTAssertEqual(agent.fileWrites, 0)
        XCTAssertEqual(login.operations, 0)
        XCTAssertFalse(model.appEnabled)
    }

    func testInspectMatrixAndCancelDoNotMutate() async {
        for runtime in [HelperRuntime.running, .loaded, .unloaded, .unknown] {
            for next in [NextLogin.on, .off, .unknown] {
                let agent = FakeAgent(runtime, next, pinned: true)
                let model = AutostartModel(service: agent)
                model.check()
                await model.work?.value
                XCTAssertEqual(model.snapshot, agent.state)
                model.review(enable: next != .on)
                XCTAssertEqual(model.preview != nil, runtime != .unknown && next != .unknown)
                model.dismiss()
                model.confirm()
                XCTAssertEqual(agent.calls, [.inspect])
                XCTAssertEqual(agent.fileWrites, 0)
            }
        }
    }

    func testConfirmRechecksWritesOnceAndVerifiesBothStatesAcrossLogin() async {
        for enable in [true, false] {
            let agent = FakeAgent(enable ? .unloaded : .running, enable ? .off : .on, pinned: true)
            let model = AutostartModel(service: agent)
            model.check()
            await model.work?.value
            model.review(enable: enable)
            XCTAssertTrue(model.preview?.impact.contains("pinned") == true)
            XCTAssertEqual(agent.fileWrites, 0)
            model.confirm()
            model.confirm()
            model.check()
            await model.work?.value
            XCTAssertEqual(agent.calls, [.inspect, .inspect, enable ? .enable : .disable, .inspect])
            XCTAssertEqual(agent.fileWrites, 1)
            XCTAssertEqual(model.result, enable ? .enabled : .disabled)
            agent.simulateLogin()
            XCTAssertEqual(model.snapshot, agent.state)
            XCTAssertTrue(agent.state.pinned)
            XCTAssertFalse(model.appEnabled || model.appAvailable)
        }
    }

    func testInspectionDriftOrLeavingSettingsInvalidatesConfirmation() async {
        for close in [false, true] {
            let agent = FakeAgent(.running, .off)
            let model = AutostartModel(service: agent)
            model.check()
            await model.work?.value
            model.review(enable: true)
            if close { agent.onInspect = { [weak model] in model?.dismiss() } }
            else { agent.state = FakeAgent(.running, .off, pinned: true).state }
            model.confirm()
            await model.work?.value
            XCTAssertEqual(agent.fileWrites, 0)
            XCTAssertEqual(agent.calls, [.inspect, .inspect])
            XCTAssertEqual(model.result, close ? nil : .changed)
        }
    }

    func testPartialFailuresAlwaysReadBackAndNeverReplay() async {
        for scenario in ["bootstrap", "throw", "unexpected", "pin", "verify"] {
            let agent = FakeAgent(.unloaded, .off, pinned: true)
            let model = AutostartModel(service: agent)
            agent.onApply = { [unowned agent] _ in
                agent.state = FakeAgent(scenario == "pin" ? .running : .unloaded, .on, pinned: scenario != "pin").state
                if scenario == "throw" { throw CancellationError() }
                if scenario == "verify" { agent.onInspect = { throw CancellationError() } }
                return scenario != "bootstrap"
            }
            model.check()
            await model.work?.value
            model.review(enable: true)
            model.confirm()
            await model.work?.value
            XCTAssertEqual(agent.calls, [.inspect, .inspect, .enable, .inspect])
            XCTAssertEqual(model.result, scenario == "verify" ? .unverified : .partial)
            XCTAssertEqual(model.snapshot, scenario == "verify" ? nil : agent.state)
        }
    }

    func testUninstallPartialExplainsRemainingFileAndRequiresNewConfirmation() async {
        let agent = FakeAgent(.running, .on, pinned: true)
        let model = AutostartModel(service: agent)
        model.check()
        await model.work?.value
        agent.onApply = { [unowned agent] _ in
            agent.state = FakeAgent(.unloaded, .on, pinned: true).state
            return false
        }
        model.review(enable: false)
        model.confirm()
        await model.work?.value
        XCTAssertEqual(model.result, .partial)
        XCTAssertTrue(model.resultText?.contains("login file remains") == true)
        XCTAssertEqual(model.repair, true)
        model.confirm()
        XCTAssertEqual(agent.fileWrites, 1)
        XCTAssertEqual(agent.calls, [.inspect, .inspect, .disable, .inspect])
    }

    func testSuccessfulCommandDoesNotProveRunningOrDisabled() async {
        for (runtime, next, repair) in [(HelperRuntime.loaded, NextLogin.on, true), (.running, .off, false)] {
            let agent = FakeAgent(runtime, next)
            let model = AutostartModel(service: agent)
            model.check()
            await model.work?.value
            XCTAssertEqual(model.repair, repair)
            model.review(enable: repair)
            XCTAssertEqual(model.preview?.action, repair ? "Repair" : "Unload")
            agent.onApply = { _ in true }
            model.confirm()
            await model.work?.value
            XCTAssertEqual(model.result, .partial)
            XCTAssertEqual(agent.fileWrites, 1)
        }
    }

    func testMainAppOptInIsIndependentAndUnavailableWithoutAnAdapter() async {
        let disabled = AutostartModel()
        XCTAssertEqual(disabled.appState, .unchecked)
        disabled.check()
        XCTAssertEqual(disabled.appState, .unavailable)
        disabled.reviewApplication(enable: true)
        disabled.confirm()
        XCTAssertNil(disabled.preview)
        XCTAssertFalse(disabled.appAvailable || disabled.appEnabled)
        let login = FakeMenuLogin(), agent = FakeAgent(.running, .on)
        let model = AutostartModel(service: agent, application: login)
        model.reviewApplication(enable: true)
        model.dismiss()
        XCTAssertEqual(login.operations, 0)
        model.check()
        await model.work?.value
        XCTAssertEqual(agent.calls, [.inspect])
        for (enabled, failure) in [(true, true), (true, false), (false, false)] {
            login.failure = failure
            model.reviewApplication(enable: enabled)
            model.confirm()
            await model.work?.value
            XCTAssertEqual(model.appEnabled, enabled && !failure)
            XCTAssertEqual(model.result, failure ? .appFailed : .appChanged)
        }
        XCTAssertEqual(agent.calls, [.inspect])
        XCTAssertEqual(login.mutations, 3)
    }

    func testMenuLoginRequiresInspectionConfirmationAndStableState() async {
        let login = FakeMenuLogin()
        let model = AutostartModel(application: login)
        model.reviewApplication(enable: true)
        XCTAssertNil(model.preview)
        XCTAssertEqual(login.operations, 0)
        login.observed = .on
        model.check()
        await model.work?.value
        XCTAssertTrue(model.appEnabled)
        model.reviewApplication(enable: false)
        XCTAssertNotNil(model.preview)
        model.dismiss()
        model.confirm()
        XCTAssertEqual(login.mutations, 0)
        model.reviewApplication(enable: false)
        login.observed = .off
        model.confirm()
        await model.work?.value
        XCTAssertEqual(login.mutations, 0)
        XCTAssertEqual(model.result, .changed)
        XCTAssertFalse(model.appEnabled)
    }

    func testMenuLoginPendingApprovalAndUnavailableNeverRetry() async {
        let login = FakeMenuLogin()
        login.needsApproval = true
        let model = AutostartModel(application: login)
        model.check()
        await model.work?.value
        model.reviewApplication(enable: true)
        model.confirm()
        model.confirm()
        await model.work?.value
        XCTAssertEqual(model.appState, .approval)
        XCTAssertFalse(model.appEnabled)
        XCTAssertEqual(model.result, .appApproval)
        for state in [AppLoginState.approval, .unavailable, .unexpected, .untrusted] {
            login.observed = state
            model.check()
            await model.work?.value
            model.reviewApplication(enable: true)
            XCTAssertNil(model.preview)
            XCTAssertFalse(model.appAvailable)
        }
        XCTAssertEqual(login.mutations, 1)
    }

    func testMissingLoginItemIsNotOffAndRegistrationRequiresVerifiedReadback() async {
        let item = FakeMenuLogin()
        item.observed = .notFound
        let model = AutostartModel(application: item)
        model.check()
        XCTAssertEqual(model.appState, .notFound)
        XCTAssertFalse(model.appAvailable)
        model.reviewApplication(enable: false)
        XCTAssertNil(model.preview)
        model.reviewApplication(enable: true)
        model.dismiss()
        model.confirm()
        XCTAssertEqual(item.mutations, 0)
        item.failure = true
        model.reviewApplication(enable: true)
        model.confirm()
        await model.work?.value
        XCTAssertEqual(model.appState, .notFound)
        XCTAssertEqual(model.result, .appFailed)
        XCTAssertEqual(item.mutations, 1)
        model.reviewApplication(enable: true)
        item.observed = .off
        model.confirm()
        await model.work?.value
        XCTAssertEqual(model.result, .changed)
        XCTAssertEqual(item.mutations, 1)
    }
}
