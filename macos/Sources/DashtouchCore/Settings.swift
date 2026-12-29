import AppKit
import SwiftUI

enum SettingsPane: String, CaseIterable {
    case general = "General"
    case device = "Device"
    case password = "Password"
    case fingers = "Fingers"
    case advanced = "Advanced"
    case about = "About"

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .device: "lightbulb"
        case .password: "lock.fill"
        case .fingers: "touchid"
        case .advanced: "slider.horizontal.3"
        case .about: "info.circle"
        }
    }

    var height: CGFloat {
        switch self {
        case .general: UI.maxHeight
        case .device: UI.maxHeight
        case .password: UI.passwordHeight
        case .fingers: UI.fingersHeight
        case .advanced: UI.maxHeight
        case .about: UI.minHeight
        }
    }
}

@MainActor protocol SettingsPresenting: AnyObject {
    var onSelect: ((SettingsPane) -> Void)? { get set }
    func present(_ pane: SettingsPane)
}

@MainActor final class SettingsController {
    private let activate: () -> Void
    private let makeWindow: () -> any SettingsPresenting
    private var window: (any SettingsPresenting)?
    // Selection lives only for this process. Closing Settings doesn't quit the app.
    private var selected: SettingsPane

    init(selectedTab: String? = nil, activate: @escaping () -> Void,
         makeWindow: @escaping () -> any SettingsPresenting) {
        selected = selectedTab.flatMap(SettingsPane.init(rawValue:)) ?? .general
        self.activate = activate
        self.makeWindow = makeWindow
    }

    func open(_ target: SettingsPane? = nil) {
        activate()
        if window == nil {
            window = makeWindow()
            window?.onSelect = { [weak self] in self?.selected = $0 }
        }
        if let target { selected = target }
        window?.present(selected)
    }
}

@MainActor final class SettingsWindow: NSObject, SettingsPresenting, NSWindowDelegate {
    let window: NSWindow
    private let tabs: ToolbarTabs
    private let password: PasswordModel
    private let fingers: FingersModel
    private let startup: AutostartModel
    private let store: StatusStore
    private var updates: Task<Void, Never>?
    var onSelect: ((SettingsPane) -> Void)?

    init(store: StatusStore, version: AppVersion, password: PasswordModel, fingers: FingersModel) {
        self.password = password
        self.fingers = fingers
        self.startup = store.startup
        self.store = store
        let tabs = ToolbarTabs()
        self.tabs = tabs
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = []
        for pane in SettingsPane.allCases {
            let view = SettingsContent(pane: pane, store: store, version: version, password: password, fingers: fingers)
            let controller = NSHostingController(rootView: view)
            controller.title = pane.rawValue
            let tab = NSTabViewItem(viewController: controller)
            tab.label = pane.rawValue
            tab.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(tab)
        }
        window = NSWindow(contentViewController: tabs)
        super.init()
        window.delegate = self
        window.isRestorable = false
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        window.setContentSize(NSSize(width: UI.settingsWidth, height: UI.minHeight))
        tabs.onChange = { [weak self] pane in self?.apply(pane) }
        select(.general)
        window.center()
    }

    func select(_ pane: SettingsPane) {
        guard let index = SettingsPane.allCases.firstIndex(of: pane) else { return }
        if tabs.selectedTabViewItemIndex != index { tabs.selectedTabViewItemIndex = index }
        apply(pane)
    }

    private func apply(_ pane: SettingsPane) {
        updates?.cancel()
        if pane == .device || pane == .advanced {
            updates = Task { [weak store] in
                while !Task.isCancelled, let store {
                    if !store.deviceBusy && !store.startup.applying { store.refresh() }
                    do { try await Task.sleep(for: .milliseconds(pane == .device ? 750 : 3000)) }
                    catch { return }
                }
            }
        }
        if pane != .general { startup.dismiss() }
        if pane == .password { password.activate() } else { endPasswordEditing() }
        if pane == .fingers { fingers.activate() } else if fingers.active { fingers.deactivate() }
        window.title = pane.rawValue
        let size = NSSize(width: UI.settingsWidth, height: min(UI.maxHeight, max(UI.minHeight, pane.height)))
        let top = window.frame.maxY
        window.setContentSize(size)
        window.setFrameTopLeftPoint(NSPoint(x: window.frame.minX, y: top))
        onSelect?(pane)
    }

    private func endPasswordEditing() {
        guard password.active else { return }
        password.deactivate()
        window.endEditing(for: nil)
    }

    func windowWillClose(_ notification: Notification) {
        updates?.cancel()
        updates = nil
        startup.dismiss()
        endPasswordEditing()
        fingers.deactivate()
    }

    func present(_ pane: SettingsPane) {
        select(pane)
        window.makeKeyAndOrderFront(nil)
    }
}

@MainActor private final class ToolbarTabs: NSTabViewController {
    var onChange: ((SettingsPane) -> Void)?

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        if let title = tabViewItem?.label, let pane = SettingsPane(rawValue: title) {
            onChange?(pane)
        }
    }
}
