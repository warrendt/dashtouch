import AppKit
import Observation

@MainActor public final class AppController: NSObject, NSApplicationDelegate {
    private let store: StatusStore
    private let password: PasswordModel
    private let fingers: FingersModel
    private let termination = FingerTermination()
    private var item: NSStatusItem?
    private lazy var settings = SettingsController(
        activate: { NSApp.activate() },
        makeWindow: { [store, password, fingers] in
            SettingsWindow(store: store, version: .current, password: password, fingers: fingers)
        }
    )
    private lazy var statusMenu = StatusMenu(
        read: { [weak self] in self?.reading ?? .checking },
        visibility: { [store] in store.setMenuOpen($0) },
        perform: { [weak self] in self?.perform($0) },
        copy: { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    )

    public override init() {
        let client = StatusClient.live()
        store = StatusStore(startup: AutostartModel(service: HelperAutostartService.live(),
                                                   application: MainAppLoginService.live()),
                             deviceClient: client, fetch: { try await client.fetch() })
        fingers = FingersModel(store: store, begin: { try await client.beginFingerSession(port: $0) })
        password = PasswordModel(resolve: { await client.resolve(expected: $0) }, writer: KeychainWriter.live(),
                                 refresh: { [store] in store.refresh() })
        super.init()
        store.onIdentity = { [weak password] in password?.observe($0) }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.item = item
        item.menu = statusMenu.menu
        NSApp.mainMenu = statusMenu.applicationMenu()
        observeStatus()
        store.refresh()
    }

    private var reading: CardReading {
        let card = store.reading.showingSave(password.saving)
        guard let activity = fingers.activity, !card.failed else { return card }
        return CardReading(state: .checking, badge: "In progress", subtitle: activity,
                           rows: card.rows, checked: card.checked, refreshing: true, failed: false)
    }

    public func applicationWillResignActive(_ notification: Notification) {
        fingers.resignActive()
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        password.deactivate()
        let pending = termination.deferQuit(for: fingers) { sender.reply(toApplicationShouldTerminate: true) }
        return pending ? .terminateLater : .terminateNow
    }

    public func applicationWillTerminate(_ notification: Notification) {
        password.deactivate()
        store.stop()
    }

    private func observeStatus() {
        let reading = withObservationTracking { self.reading } onChange: { [weak self] in
            Task { @MainActor in self?.observeStatus() }
        }
        let image = NSImage(systemSymbolName: reading.state.symbol, accessibilityDescription: "Dashtouch")
        if let image {
            image.size = NSSize(width: UI.barIcon, height: UI.barIcon)
            image.isTemplate = true
        }
        item?.button?.image = image
        item?.button?.toolTip = reading.safeDetail
        statusMenu.updateCard()
    }

    private func perform(_ command: MenuCommand) {
        switch command {
        case .refresh: store.refresh()
        case .settings: settings.open()
        case .about: settings.open(.about)
        case .quit:
            NSApp.terminate(nil)
        }
    }
}
