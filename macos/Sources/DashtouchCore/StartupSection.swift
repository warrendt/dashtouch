import SwiftUI

struct StartupSection: View {
    let model: AutostartModel
    let hint: Bool?

    private var guidance: String {
        if model.snapshot == nil { return "Choose Check Status to inspect the helper before changing startup." }
        if !model.canChange && !model.busy && model.preview == nil {
            return "Startup couldn’t be verified. Check the helper installation before trying again."
        }
        return "These are the last checked states. The helper can run without the menu app."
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
            Toggle("Start helper at login", isOn: Binding(
                get: { model.snapshot.map { $0.nextLogin == .on } ?? (hint == true) },
                set: { model.review(enable: $0) }
            ))
            .toggleStyle(.switch).disabled(!model.canChange)
            Toggle(isOn: Binding(get: { model.appEnabled }, set: { model.reviewApplication(enable: $0) })) {
                Text("Open Dashtouch at login")
                if !model.appAvailable { Text("Available in a signed build.").font(.caption).foregroundStyle(.secondary) }
            }
            .toggleStyle(.switch).disabled(!model.appAvailable || model.busy)
            if model.applying {
                Label("Updating and verifying startup…", systemImage: "arrow.clockwise")
            } else if let result = model.result, let message = model.resultText {
                let tone: Condition = result.success ? .good : .warning
                HStack(alignment: .firstTextBaseline, spacing: UI.m) {
                    Image(systemName: tone.symbol).symbolRenderingMode(.hierarchical)
                        .foregroundStyle(tone.color).frame(width: UI.symbol)
                    Text(message).fixedSize(horizontal: false, vertical: true)
                }
                if !result.success {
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
