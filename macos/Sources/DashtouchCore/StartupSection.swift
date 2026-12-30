import SwiftUI

struct StartupSection: View {
    let model: AutostartModel
    let hint: Bool?

    private var guidance: String {
        if model.snapshot == nil { return "Choose Check Status to see which helper is running. If Python appears in the Dock, switch to the built-in helper here." }
        if model.snapshot?.owner == .foreign {
            return "Another job uses this helper’s name. Dashtouch won’t change it. Check its source in Login Items."
        }
        if let state = model.snapshot, state.owner == .checkout {
            return state.runtime == .unknown || state.nextLogin == .unknown ?
                "A development helper was found. Check Status again before switching." :
                "This helper comes from a development checkout. Switch to run it from this app instead."
        }
        if !model.canChange && !model.busy && model.preview == nil {
            return "Startup couldn’t be verified. Check the helper installation before trying again."
        }
        return model.snapshot?.owner == .bundled ? "The built-in helper can run without the menu app." :
            "No helper job is installed. The helper can run without the menu app."
    }

    private var menuLoginDetail: String {
        switch model.appState {
        case .unchecked: "Choose Check Status to inspect Login Items."
        case .off: "Off. The helper has its own startup setting."
        case .on: "The menu app will open when you log in."
        case .approval: "Allow Dashtouch in System Settings → General → Login Items, then check again."
        case .unavailable: "Login Items support is unavailable. Reopen the installed app."
        case .untrusted: "Couldn’t verify this app. Open the signed copy in Applications and check again."
        case .notFound: "macOS couldn’t find a login item. Register this app to request startup and check the result."
        case .unexpected: "Unrecognised status. Check System Settings → General → Login Items."
        }
    }

    var body: some View {
        Section {
            LabeledContent("Helper now") {
                HStack(spacing: UI.m) {
                    if model.busy { ProgressView().controlSize(.small) }
                    ReadingValue(reading: model.runtimeReading).fixedSize()
                    Button("Check Status", action: model.check)
                        .controlSize(.small).disabled(model.busy || model.preview != nil)
                }
            }
            LabeledContent("Next login") {
                HStack(spacing: UI.m) {
                    ReadingValue(reading: model.loginReading(hint: hint))
                    if let enable = model.repair {
                        Button(enable ? "Repair…" : "Unload…") { model.review(enable: enable) }
                            .controlSize(.small)
                    }
                }
            }
            if model.snapshot?.owner == .checkout {
                if model.canSwitch {
                    Button("Switch to the built-in helper…", action: model.reviewSwitch)
                        .buttonStyle(.borderedProminent)
                }
            } else if model.snapshot?.owner != .foreign {
                Toggle("Start helper at login", isOn: Binding(
                    get: { model.snapshot.map { $0.nextLogin == .on } ?? (hint == true) },
                    set: { model.review(enable: $0) }
                ))
                .toggleStyle(.switch).disabled(!model.canChange)
            }
            if model.appAvailable {
                Toggle(isOn: Binding(get: { model.appEnabled }, set: { model.reviewApplication(enable: $0) })) {
                    loginLabel
                }
                .toggleStyle(.switch).disabled(model.busy || model.preview != nil)
            } else {
                HStack {
                    loginLabel
                    if model.canRegister {
                        Spacer()
                        Button("Register…") { model.reviewApplication(enable: true) }
                            .disabled(model.busy || model.preview != nil)
                    }
                }
            }
            if model.applying {
                Label("Updating and verifying startup…", systemImage: "arrow.clockwise")
            } else if let result = model.result, let message = model.resultText {
                let tone: Condition = result.success ? .good : .warning
                HStack(alignment: .firstTextBaseline, spacing: UI.m) {
                    Image(systemName: tone.symbol).symbolRenderingMode(.hierarchical)
                        .foregroundStyle(tone.color).frame(width: UI.symbol)
                    Text(message).fixedSize(horizontal: false, vertical: true)
                }
                if !result.success && result != .appApproval && result != .appFailed {
                    DisclosureGroup("Show Details") {
                        Text("\(model.runtimeReading.value) · \(model.loginReading(hint: nil).value)")
                            .font(.callout.monospaced()).textSelection(.enabled)
                    }
                }
            }
        } header: {
            Text("Startup")
        } footer: {
            SectionFooter(guidance)
        }
    }

    private var loginLabel: some View {
        VStack(alignment: .leading) {
            Text("Open Dashtouch at login")
            Text(menuLoginDetail).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct StartupConfirmation: View {
    let change: StartupChange
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: UI.l) {
            Label(change.title, systemImage: "power").font(.headline)
            Text(change.impact).fixedSize(horizontal: false, vertical: true)
            if case .helper = change {
                Text("com.dashtouch.helper").font(.callout.monospaced()).foregroundStyle(.secondary)
            }
            HStack(spacing: UI.m) {
                Spacer()
                if change.enabling {
                    Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                    Button(change.action, action: confirm).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.defaultAction)
                    Button(change.action, role: .destructive, action: confirm)
                }
            }
        }.padding(UI.xxl).frame(width: UI.fingerSheetWidth, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true).onExitCommand(perform: cancel)
    }
}
