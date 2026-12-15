import SwiftUI

struct FingersPane: View {
    let model: FingersModel

    private var hint: String {
        if model.store.failed { return "The helper is unavailable. Start it, then refresh." }
        guard let status = model.store.snapshot else { return "Checking the helper…" }
        if status.portProblem || !status.connected { return status.detail }
        guard let index = model.index else { return "Waiting for the board’s slot list. Refresh to check again." }
        if status.paused { return "Matching is paused. Finish the other edit, then refresh." }
        if status.sensorReading.condition != .good { return status.detail }
        if !model.canManage && model.phase == .idle { return "The board isn’t ready for changes. Refresh to check again." }
        if index.capacity == nil { return "Capacity is unknown. Refresh before enrolling." }
        if index.freeSlot == nil { return "All slots are full. Delete a finger to free a slot." }
        return "Fingerprints stay on the sensor. Names are stored by the helper on this Mac."
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: UI.m) {
                    Label("Enrolled", systemImage: "touchid")
                    Text(model.index?.countText ?? "Unknown").foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    if model.store.isRefreshing { ProgressView().controlSize(.small) }
                    Button { model.store.refresh() } label: { Image(systemName: "arrow.clockwise") }
                        .help("Refresh").buttonStyle(.borderless).disabled(model.store.isRefreshing || model.work != nil)
                    Button("Enrol Finger…") {
                        if let slot = model.index?.freeSlot { model.review(.enrol(slot)) }
                    }
                    .disabled(!model.canManage || model.index?.freeSlot == nil)
                }
                if model.releaseUnconfirmed {
                    Label(FingerResult.releaseUnknown.message, systemImage: Condition.warning.symbol)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Sensor Capacity")
            } footer: {
                SectionFooter(hint)
            }
            if let index = model.index {
                Section("Enrolled Fingers") {
                    if index.slots.isEmpty {
                        HStack(spacing: UI.m) {
                            Image(systemName: "touchid").font(.title3).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: UI.xxs) {
                                Text("No fingers enrolled").font(.headline)
                                Text("Enrol a finger to add it to this board.").font(.footnote).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, UI.s)
                    } else {
                        ForEach(index.slots) { slot in slotRow(slot) }
                    }
                }
            }
        }
        .sheet(isPresented: Binding(get: { model.showingSheet }, set: { shown in
            if !shown && model.showingSheet { model.dismiss() }
        })) {
            FingerSheet(model: model)
        }
    }

    private func slotRow(_ slot: FingerSlot) -> some View {
        HStack(spacing: UI.m) {
            VStack(alignment: .leading, spacing: UI.xxs) {
                Text(verbatim: slot.label ?? "Unnamed").font(.body).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(slot.label == nil ? Color.secondary : Color.primary)
                    .textSelection(.enabled)
                Text("Slot \(slot.id)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Button(slot.label == nil ? "Name…" : "Rename…") { model.review(.name(slot)) }
            Button("Delete…") { model.review(.delete(slot)) }
        }
        .buttonStyle(.bordered).controlSize(.small).disabled(!model.canManage)
    }
}

extension FingerResult {
    var message: String {
        switch self {
        case .enrolled: "The board confirmed the new slot. You can name it now or later."
        case .deleted: "The refreshed slot list confirms this finger was deleted."
        case .renamed: "The helper confirmed the new name and matching has resumed."
        case .cancelled: "Monitoring stopped. The board may still finish. Refresh before starting again."
        case .failure: "The sensor couldn’t complete the request. Refresh the slot list before trying again."
        case .timeout: "The board didn’t confirm in time. It may still finish. Refresh to check the slot."
        case .disconnected: "The board disconnected. Reconnect it and refresh to check the slot."
        case .uncertain: "The result couldn’t be verified. Refresh the slot list before trying again."
        case .changed: "The board or slot changed. Refresh and check your selection."
        case .pauseFailed: "Couldn’t confirm the pause. Refresh before editing a name."
        case .pauseLost: "Matching is no longer paused. The editor closed without saving."
        case .releaseUnknown: "Couldn’t confirm resume. Refresh to check. The board’s pause expires after 90 seconds."
        }
    }
}

struct FingerSheet: View {
    @Bindable var model: FingersModel

    var body: some View {
        VStack(alignment: .leading, spacing: UI.l) {
            if let intent = model.intent {
                switch model.phase {
                case .review: preview(intent)
                case .editing, .reviewName: editor(intent.slot)
                case .result(let outcome): result(outcome, intent: intent)
                case .idle: EmptyView()
                default: progress(intent)
                }
            }
        }
        .padding(UI.xxl).frame(width: UI.fingerSheetWidth, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onExitCommand { model.dismiss() }
    }

    @ViewBuilder private func preview(_ intent: FingerIntent) -> some View {
        switch intent {
        case .enrol(let slot):
            title("Enrol a finger in slot \(slot)?", "touchid")
            Text("Use the same finger twice. Its fingerprint will be stored on the sensor.")
            actions("Start Enrolment", action: model.confirm)
        case .name(let slot):
            title("Pause matching for slot \(slot.id)?", "pause.circle")
            Text("Matching pauses while you edit the name. It resumes when you save or cancel.")
            actions("Pause and Edit…", action: model.confirm)
        case .delete(let slot):
            title("Delete the finger in slot \(slot.id)?", "trash")
            Text(verbatim: slot.label ?? "Unnamed").font(.headline).fixedSize(horizontal: false, vertical: true)
            Text("This removes the fingerprint from the board. Its name may be lost even if deletion fails. This can’t be undone.")
            HStack(spacing: UI.m) {
                Spacer()
                Button("Cancel", role: .cancel, action: model.dismiss).keyboardShortcut(.defaultAction)
                Button("Delete Finger", role: .destructive, action: model.confirm).tint(.red)
            }
        }
    }

    @ViewBuilder private func progress(_ intent: FingerIntent) -> some View {
        let step = switch model.phase {
        case .place: 1
        case .lift: 2
        case .second: 3
        default: 0
        }
        let prompt = switch model.phase {
        case .place: "Place your finger on the sensor"
        case .lift: "Lift your finger"
        case .second: "Place the same finger again"
        case .verifying: "Checking the board’s slot list…"
        case .saving: "Saving the name…"
        case .finishing: "Finishing…"
        default: "Waiting for the helper…"
        }
        title(prompt, step > 0 ? "touchid" : "arrow.clockwise")
        if step > 0 {
            ProgressView(value: Double(step), total: 3).progressViewStyle(.linear)
            Text("Slot \(intent.slot) · Step \(step) of 3").monospacedDigit().foregroundStyle(.secondary)
        } else { ProgressView().controlSize(.small) }
        if case .name = intent {
            if model.phase == .starting {
                HStack { Spacer(); Button("Cancel", role: .cancel, action: model.dismiss) }
            }
        } else {
            Text("Cancel stops monitoring. The board may still finish the request.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Cancel", role: .cancel, action: model.cancel).disabled(model.stopping) }
        }
    }

    @ViewBuilder private func editor(_ slot: Int) -> some View {
        title("Finger name · Slot \(slot)", "touchid")
        Label("Matching paused", systemImage: "pause.circle.fill").foregroundStyle(.secondary)
        if model.phase == .editing {
            TextField("Finger name", text: $model.draft, prompt: Text("For example, Left thumb"))
                .textFieldStyle(.roundedBorder).disabled(!model.canEdit)
                .onSubmit { model.reviewName() }
            Text("Use a different name of up to 64 characters. Names stay on this Mac.")
                .font(.footnote).foregroundStyle(.secondary)
            actions("Review Name…", disabled: !model.validName, action: model.reviewName)
        } else {
            Text(verbatim: model.proposedName).font(.headline).fixedSize(horizontal: false, vertical: true)
            Text("Save this name on this Mac and resume matching?")
            HStack(spacing: UI.m) {
                Button("Edit", action: model.backToEditing)
                Spacer()
                Button("Cancel", role: .cancel, action: model.dismiss)
                Button("Save Name", action: model.confirmName).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder private func result(_ outcome: FingerResult, intent: FingerIntent) -> some View {
        let success = [.enrolled, .deleted, .renamed].contains(outcome)
        let heading = switch outcome {
        case .enrolled: "Finger enrolled"
        case .deleted: "Finger deleted"
        case .renamed: "Name saved"
        case .timeout: "Confirmation timed out"
        case .cancelled: "Monitoring stopped"
        case .failure: "Sensor reported a failure"
        case .releaseUnknown: "Check matching status"
        default: "Check the board"
        }
        let tone: Condition = success ? .good : .warning
        HStack(spacing: UI.m) {
            Image(systemName: tone.symbol).symbolRenderingMode(.hierarchical).foregroundStyle(tone.color)
            Text(heading).font(.headline)
            Spacer()
            Text("Slot \(intent.slot)").font(.subheadline).foregroundStyle(.secondary)
        }
        Text(outcome.message)
        HStack(spacing: UI.m) {
            Spacer()
            Button("Done", action: model.dismiss).keyboardShortcut(.defaultAction)
            if outcome == .enrolled, let row = model.index?.slots.first(where: { $0.id == intent.slot }), row.label == nil {
                Button("Name…") { model.dismiss(); model.review(.name(row)) }
            }
        }
    }

    private func title(_ text: String, _ icon: String) -> some View {
        Label(text, systemImage: icon).font(.headline)
    }

    private func actions(_ label: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        HStack(spacing: UI.m) {
            Spacer()
            Button("Cancel", role: .cancel, action: model.dismiss).keyboardShortcut(.cancelAction)
            Button(label, action: action).buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction).disabled(disabled)
        }
    }
}
