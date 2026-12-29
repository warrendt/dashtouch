import SwiftUI

struct AppVersion {
    let version: String
    let build: String

    static var current: Self {
        let info = Bundle.main.infoDictionary
        return Self(version: info?["CFBundleShortVersionString"] as? String ?? "Development",
                    build: info?["CFBundleVersion"] as? String ?? "local")
    }
}

struct SectionFooter: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsContent: View {
    let pane: SettingsPane
    let store: StatusStore
    let version: AppVersion
    let password: PasswordModel
    let fingers: FingersModel

    var body: some View {
        Group {
            switch pane {
            case .general:
                Form { general }
                    .sheet(isPresented: Binding(get: { store.startup.preview != nil }, set: { visible in
                        if !visible && store.startup.preview != nil { store.startup.dismiss() }
                    })) {
                        if let change = store.startup.preview {
                            StartupConfirmation(change: change, cancel: store.startup.dismiss,
                                                confirm: store.startup.confirm)
                        }
                    }
            case .device:
                Form {
                    DeviceControls(store: store)
                        .disabled(password.saving || fingers.work != nil || store.startup.applying)
                    integrations
                }
            case .password: PasswordPane(model: password).disabled(fingers.work != nil || store.startup.applying || store.deviceBusy)
            case .fingers: FingersPane(model: fingers).disabled(password.saving || store.startup.applying || store.deviceBusy)
            case .advanced:
                Form {
                    SupportView(store: store)
                        .disabled(password.saving || fingers.work != nil || store.startup.applying)
                    advanced
                }
            case .about: Form { about }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(width: UI.settingsWidth, height: pane.height)
    }

    private func field(_ label: String, _ value: String) -> some View {
        LabeledContent(label) {
            Text(value).foregroundStyle(.secondary).lineLimit(2)
                .multilineTextAlignment(.trailing).textSelection(.enabled)
        }
    }

    @ViewBuilder private var general: some View {
        StartupSection(model: store.startup, hint: store.loginHint)
            .disabled(password.saving || fingers.work != nil || store.deviceBusy)
        Section {
            field("Device Status", "At launch and when the menu opens")
            field("While the Menu Is Open", "Every \(StatusStore.pollSeconds) seconds")
        } header: {
            Text("Refresh")
        } footer: {
            SectionFooter("Device and Advanced also refresh while you view them.")
        }
        Section("Keyboard Shortcuts") {
            ForEach([MenuCommand.refresh, .settings, .quit], id: \.rawValue) { command in
                field(command.rawValue, "⌘" + command.shortcut.uppercased())
            }
        }
    }

    private var helper: Reading {
        if store.failed { return Reading(name: "Helper", value: "Unavailable", condition: .problem) }
        if store.snapshot == nil { return Reading(name: "Helper", value: "Checking…", condition: .neutral) }
        return Reading(name: "Helper", value: "Reachable", condition: .good)
    }

    @ViewBuilder private var integrations: some View {
        let card = store.reading
        Section {
            LabeledContent {
                HStack(spacing: UI.m) {
                    if store.isRefreshing { ProgressView().controlSize(.small) }
                    ReadingValue(reading: helper)
                    Button("Re-check") { store.refresh() }
                        .buttonStyle(.bordered).controlSize(.small).disabled(store.isRefreshing)
                }
            } label: {
                Label("Dashtouch Helper", systemImage: "puzzlepiece.extension")
            }
        } header: {
            Text("Local Service")
        } footer: {
            SectionFooter("Dashtouch looks for the helper on this Mac using its published port, or port 3274 by default.")
        }

        Section {
            if card.rows.isEmpty {
                Text(card.subtitle).foregroundStyle(.secondary)
            } else {
                ForEach(card.rows.filter { $0.name != "Next login" }, id: \.name) { row in
                    LabeledContent(row.name) { ReadingValue(reading: row).textSelection(.enabled) }
                }
            }
        } header: {
            Text(card.failed && card.checked != nil ? "Last Reading · Stale" : "Device Status")
        } footer: {
            if !card.rows.isEmpty { SectionFooter(card.subtitle) }
        }
    }

    @ViewBuilder private var advanced: some View {
        let card = store.reading
        Section {
            field("Connection", "Local only (127.0.0.1)")
            LabeledContent("Request") {
                Text("GET /api/status").font(.callout.monospaced()).foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            field("Timeout", "2 seconds")
        } header: {
            Text("Helper Connection")
        } footer: {
            SectionFooter("Status checks are read-only. The app won’t follow redirects.")
        }
        Section {
            field("Last Successful Check", card.checked?.formatted(date: .abbreviated, time: .standard) ?? "None")
            field("Last Result", card.failed ? "Refresh failed" : card.checked == nil ? "Checking…" : "Received")
        } header: {
            Text("Diagnostics")
        } footer: {
            SectionFooter(card.subtitle)
        }
    }

    @ViewBuilder private var about: some View {
        Section {
            VStack(spacing: UI.s) {
                Image(systemName: "touchid").resizable().scaledToFit()
                    .foregroundStyle(Color.accentColor)
                    .frame(width: UI.aboutIcon, height: UI.aboutIcon)
                    .accessibilityHidden(true)
                Text("Dashtouch").font(.title3.bold())
                Text("Version \(version.version) (\(version.build))").foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text("Device and sensor status in your menu bar.").font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.vertical, UI.s).frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
        }
        Section {
            Link(destination: URL(string: "https://github.com/warrendt/dashtouch")!) {
                HStack(spacing: UI.m) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right").frame(width: UI.barIcon)
                    Text("Project on GitHub…")
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.caption)
                }
            }.buttonStyle(.plain)
        } footer: {
            Text("© 2026 Zimeng Xiong · MIT License").font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}
