import SwiftUI

private extension BoardProblem {
    var guidance: String {
        switch self {
        case .unavailable: "Can’t reach the helper. Start it, then re-check."
        case .disconnected: "Connect your board, then re-check."
        case .ambiguous: "Board identity is ambiguous. Connect one board and re-check."
        case .missing: "No board serial reported. Update and restart the helper."
        case .unsupported: "Unsupported board serial. Check the helper’s serial setting."
        case .changed: "The board changed. Re-check it before entering a password."
        case .expired: "The board check expired. Re-check to continue."
        }
    }
}

struct PasswordPane: View {
    let model: PasswordModel

    var body: some View {
        Form {
            destination
            editor
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .sheet(isPresented: Binding(get: { model.confirmation != nil }, set: { shown in
            if !shown, model.confirmation != nil { model.cancel() }
        })) {
            if let account = model.confirmation {
                PasswordConfirmation(account: account, cancel: model.cancel, confirm: model.confirm)
            }
        }
    }

    private var destination: some View {
        Section {
            LabeledContent {
                Text("DashboardTouch").foregroundStyle(.secondary)
            } label: {
                Label("Keychain Item", systemImage: "lock.fill")
            }
            LabeledContent("Board") {
                switch model.identity {
                case .success(let account):
                    Text(verbatim: account.serial).font(.body.monospaced())
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                case .failure:
                    Text("Not verified").foregroundStyle(.secondary)
                case nil:
                    ProgressView().controlSize(.small)
                }
            }
            if case .failure(let reason) = model.identity {
                HStack(spacing: UI.m) {
                    feedback(reason.guidance, .warning)
                    Spacer(minLength: UI.xs)
                    Button("Re-check") { model.recheck() }.controlSize(.small).disabled(model.saving)
                }
            }
        } header: {
            Text("Destination")
        } footer: {
            SectionFooter("Only the copy used by Dashtouch changes. Your Mac login password stays the same.")
        }
    }

    private var editor: some View {
        Section {
            LabeledContent("Mac Password") {
                SecureField("Mac Password", text: model.editor, prompt: Text("Enter password"))
                    .id(model.editorID)
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .frame(width: UI.passwordWidth)
                    .textFieldStyle(.roundedBorder)
                    .privacySensitive()
                    .autocorrectionDisabled()
                    .disabled(!model.canEdit)
                    .onSubmit { model.review() }
            }
            if !model.isEmpty && !model.valid {
                feedback("Use up to 127 printable ASCII characters, without leading or trailing spaces.", .warning)
            }
            HStack(spacing: UI.m) {
                if model.saving {
                    ProgressView().controlSize(.small)
                    Text("Saving to Keychain…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Clear") { model.cancel() }.disabled(!model.canEdit || model.isEmpty)
                Button("Store Password…") { model.review() }.disabled(!model.canReview)
            }
            if let result = model.result {
                switch result {
                case .saved: feedback("Saved to Keychain.", .good)
                case .cancelled: feedback("Cancelled. Nothing was saved.", .neutral)
                case .denied: feedback("Keychain access denied. Check access and try again.", .warning)
                case .failed: feedback("Couldn’t save. Check your default keychain and try again.", .problem)
                }
            }
        } header: {
            Text("Stored Password")
        } footer: {
            SectionFooter("The helper may take up to 5 seconds to use the updated password.")
        }
    }

    private func feedback(_ text: String, _ condition: Condition) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: UI.m) {
            Image(systemName: condition.symbol).symbolRenderingMode(.hierarchical)
                .foregroundStyle(condition.color).frame(width: UI.symbol)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// The sheet receives the destination and actions, never the editor binding.
struct PasswordConfirmation: View {
    let account: BoardAccount
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: UI.l) {
            Label("Store this password in Keychain?", systemImage: "lock.fill").font(.headline)
            Text("Create or replace the DashboardTouch item for this board:")
            Text(verbatim: account.serial).font(.body.monospaced()).fixedSize(horizontal: false, vertical: true)
            Text("This won’t change your Mac login password.").foregroundStyle(.secondary)
            HStack(spacing: UI.m) {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button("Store Password", action: confirm)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(UI.xxl).frame(width: UI.settingsWidth - UI.xxl * 2)
    }
}
