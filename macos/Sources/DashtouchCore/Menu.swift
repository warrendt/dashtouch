import AppKit
import SwiftUI

enum MenuCommand: String {
    case refresh = "Refresh"
    case settings = "Settings…"
    case about = "About Dashtouch"
    case quit = "Quit Dashtouch"

    var shortcut: String {
        switch self {
        case .refresh: "r"
        case .settings: ","
        case .about: ""
        case .quit: "q"
        }
    }
}

enum MenuEntry: Equatable {
    case card, divider, command(MenuCommand)

    static let entries: [Self] = [.card, .divider, .command(.refresh), .command(.settings),
                                  .command(.about), .divider, .command(.quit)]
}

enum BarState: CaseIterable {
    case checking, fresh, attention, unavailable
    var symbol: String {
        switch self {
        case .checking: "circle.dotted"
        case .fresh: "touchid"
        case .attention: "exclamationmark.triangle"
        case .unavailable: "xmark.octagon"
        }
    }
}

@MainActor final class StatusMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu()
    private let read: () -> CardReading
    private let visibility: (Bool) -> Void
    private let performCommand: (MenuCommand) -> Void
    private let copy: (String) -> Void
    private lazy var host = NSHostingView(rootView: StatusCard(reading: read(), copy: copy))

    init(read: @escaping () -> CardReading, visibility: @escaping (Bool) -> Void,
         perform: @escaping (MenuCommand) -> Void, copy: @escaping (String) -> Void) {
        self.read = read
        self.visibility = visibility
        self.performCommand = perform
        self.copy = copy
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    func updateCard() {
        host.rootView = StatusCard(reading: read(), copy: copy)
        host.setFrameSize(host.fittingSize)
    }

    // The focused Settings window also needs the app's shortcuts when the
    // status item isn't tracking. Both menus use the same command targets.
    func applicationMenu() -> NSMenu {
        let main = NSMenu()
        let commands = NSMenu(title: "Dashtouch")
        let appItem = NSMenuItem()
        main.addItem(appItem)
        appItem.submenu = commands
        populate(commands, includeCard: false)
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        windowItem.submenu = window
        return main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        updateCard()
        populate(menu, includeCard: true)
    }

    private func populate(_ menu: NSMenu, includeCard: Bool) {
        for entry in MenuEntry.entries {
            switch entry {
            case .card:
                guard includeCard else { continue }
                let item = NSMenuItem()
                item.view = host
                menu.addItem(item)
            case .divider:
                if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            case let .command(command):
                let item = NSMenuItem(title: command.rawValue, action: #selector(dispatch(_:)),
                                      keyEquivalent: command.shortcut)
                item.target = self
                item.representedObject = command
                menu.addItem(item)
            }
        }
    }

    @objc private func dispatch(_ sender: NSMenuItem) {
        if let command = sender.representedObject as? MenuCommand { performCommand(command) }
    }

    func menuWillOpen(_ menu: NSMenu) { visibility(true) }
    func menuDidClose(_ menu: NSMenu) { visibility(false) }
}
