import AppKit
import SwiftUI

enum MenuCommand: String {
    case refresh = "Refresh"
    case quit = "Quit Dashtouch"

    var shortcut: String {
        switch self {
        case .refresh: "r"
        case .quit: "q"
        }
    }
}

enum MenuEntry: Equatable {
    case card, divider, command(MenuCommand)

    static let entries: [Self] = [.card, .divider, .command(.refresh), .divider, .command(.quit)]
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

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        updateCard()
        for entry in MenuEntry.entries {
            switch entry {
            case .card:
                let item = NSMenuItem()
                item.view = host
                menu.addItem(item)
            case .divider:
                menu.addItem(.separator())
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
