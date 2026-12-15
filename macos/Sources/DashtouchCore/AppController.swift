import AppKit
import Observation

@MainActor public final class AppController: NSObject, NSApplicationDelegate {
    private let store: StatusStore
    private var item: NSStatusItem?
    private lazy var settings = SettingsController(
        activate: { NSApp.activate() },
        makeWindow: { [store] in SettingsWindow(store: store, version: .current) }
    )
    private lazy var statusMenu = StatusMenu(
        read: { [store] in store.reading },
        visibility: { [store] in store.setMenuOpen($0) },
        perform: { [weak self] in self?.perform($0) },
        copy: { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    )

    public override init() {
        let client = StatusClient.live()
        store = StatusStore(fetch: { try await client.fetch() })
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.item = item
        item.menu = statusMenu.menu
        NSApp.mainMenu = statusMenu.applicationMenu()
        observeStatus()
        store.refresh()
    }

    private func observeStatus() {
        let reading = withObservationTracking { store.reading } onChange: { [weak self] in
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
            store.stop()
            NSApp.terminate(nil)
        }
    }
}
