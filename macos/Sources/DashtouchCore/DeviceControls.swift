import SwiftUI

private extension RingColour {
    var tint: Color {
        switch self {
        case .off: .clear
        case .red: .red
        case .blue: .blue
        case .purple: .purple
        case .green: .green
        case .yellow: .yellow
        case .cyan: .cyan
        case .white: .white
        }
    }
}

private struct RingSample: View {
    let colour: RingColour?
    var breathing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !breathing || reduceMotion)) { frame in
            Circle().stroke(.secondary.opacity(0.6), lineWidth: 7)
                .overlay(Circle().stroke(colour?.tint ?? .clear, lineWidth: 5)
                    .opacity(breathing && !reduceMotion ? 0.65 + 0.35 * cos(frame.date.timeIntervalSinceReferenceDate * 2) : 1))
                .frame(width: 26, height: 26).padding(4)
        }.accessibilityHidden(true)
    }
}

struct DeviceControls: View {
    let store: StatusStore
    @State private var model = DeviceModel()

    private var locked: Bool { store.deviceBusy || model.pending != nil || model.blocker(store) != nil }

    var body: some View {
        let reading = RingReading.current(store.snapshot, failed: store.failed)
        let settings = store.snapshot?.device.settings
        Section("Ring light") {
            HStack(spacing: 12) {
                RingSample(colour: reading.colour)
                Text(reading.label).fontWeight(.medium)
                Spacer()
                Button("Refresh") { store.refresh() }.disabled(store.deviceBusy || store.isRefreshing)
            }
            if let reason = model.blocker(store) { Text(reason).fixedSize(horizontal: false, vertical: true) }
            if let settings {
                ringOptions(settings)
                legend(settings)
            }
        }
        .onChange(of: store.snapshot?.device.settings) { model.cancel() }
        .onChange(of: store.snapshot?.identity) { model.cancel() }
        .onChange(of: store.failed) { model.cancel() }
        if let settings {
            Section("Typing") {
                Toggle("Press Return after typing the password", isOn: Binding(
                    get: { settings.press_enter }, set: { model.preview(.press_enter, $0 ? 1 : 0, store) }
                )).disabled(locked)
                confirmation(.press_enter)
            }
            Section("Sensor wiring") {
                if let swapped = settings.fp_swap {
                    Picker("Board pins", selection: selection(.fp_swap, swapped ? 1 : 0)) {
                        Text("Standard · TX 5, RX 16").tag(0)
                        Text("Swapped · TX 16, RX 5").tag(1)
                    }.disabled(locked)
                    Text("Connect board TX to sensor RX and board RX to sensor TX. Change only if your wiring requires it.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    confirmation(.fp_swap)
                } else { Text("This board hasn’t reported a pin orientation.") }
            }
        }
        if let message = model.message { Section { Text(message).fixedSize(horizontal: false, vertical: true) } }
    }

    private func selection(_ key: DeviceSetting, _ current: Int) -> Binding<Int> {
        Binding(get: { model.pending?.key == key ? model.pending?.value ?? current : current },
                set: { model.preview(key, $0, store) })
    }

    @ViewBuilder private func ringOptions(_ settings: DeviceSettings) -> some View {
        let colour = selection(.idle_color, settings.idle_color)
        let style = selection(.idle_style, settings.idle_style)
        let sample = RingColour(rawValue: colour.wrappedValue)
        HStack(spacing: 12) {
            RingSample(colour: sample, breathing: sample != .off && style.wrappedValue == 2)
            Picker("Idle colour", selection: colour) {
                ForEach(RingColour.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
            }.disabled(locked)
        }
        if sample != .off {
            Picker("Idle style", selection: style) {
                Text("Steady").tag(1)
                Text("Breathing").tag(2)
            }.pickerStyle(.segmented).disabled(locked)
        }
        if let warning = sample?.warning {
            Label(warning, systemImage: "exclamationmark.triangle").font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        confirmation(.idle_color)
        confirmation(.idle_style)
        Text("The R503 has no separate brightness setting. Off hides only the idle light.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func legend(_ settings: DeviceSettings) -> some View {
        let ready = RingColour(rawValue: settings.idle_color)
        return LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)]) {
            signal(ready, "Ready · \(ready?.name ?? "Unknown")")
            ForEach(RingColour.allCases, id: \.rawValue) { colour in
                if let meaning = colour.signal { signal(colour, "\(meaning) · \(colour.name)") }
            }
        }.font(.caption)
    }

    private func signal(_ colour: RingColour?, _ label: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(colour?.tint ?? .clear).overlay(Circle().stroke(.secondary, lineWidth: 0.6))
                .frame(width: 9, height: 9).accessibilityHidden(true)
            Text(label).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func confirmation(_ key: DeviceSetting) -> some View {
        if model.saving == key {
            ProgressView("Verifying with the board…").controlSize(.small)
        } else if let change = model.pending, change.key == key {
            VStack(alignment: .leading, spacing: 8) {
                Group {
                    switch key {
                    case .idle_color: Text("Preview: \(RingColour(rawValue: change.value)?.name ?? "Unknown"). Apply this idle colour?")
                    case .idle_style: Text(change.value == 2 ? "Use breathing light when idle?" : "Use steady light when idle?")
                    case .press_enter: Text(change.value == 1 ? "Return can submit the password immediately. Turn it on?" : "You’ll need to press Return yourself. Turn automatic Return off?")
                    case .fp_swap:
                        Text("\(change.value == 1 ? "Swap" : "Restore") the pins? Fingerprint matching will stop. Unplug the board, check the wiring, then reconnect it to restart. If the sensor fails, restore the previous setting over USB and restart again.")
                    }
                }.fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Cancel") { model.cancel() }
                    Button(key == .fp_swap ? "Change Pins" : "Apply", role: key == .fp_swap ? .destructive : nil) {
                        Task { await model.confirm(store) }
                    }.disabled(store.deviceBusy || model.blocker(store) != nil)
                }
            }
        }
    }
}
