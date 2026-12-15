import SwiftUI

enum UI {
    static let xxs: CGFloat = 2, xs: CGFloat = 4, s: CGFloat = 6, m: CGFloat = 8
    static let l: CGFloat = 12, xl: CGFloat = 16, xxl: CGFloat = 20, xxxl: CGFloat = 24
    static let cardWidth: CGFloat = 310, cardInset: CGFloat = 14, symbol: CGFloat = 16
    static let barIcon: CGFloat = 18, pillHeight: CGFloat = 18, row: CGFloat = 22
    static let settingsWidth: CGFloat = 540, minHeight: CGFloat = 320, maxHeight: CGFloat = 640
    static let passwordWidth: CGFloat = 280, passwordHeight: CGFloat = 384
    static let fingersHeight: CGFloat = 462, fingerSheetWidth: CGFloat = 420
    static let aboutIcon: CGFloat = 92, aboutRadius: CGFloat = 16
}

enum Condition: Equatable {
    case good, warning, problem, neutral, paused

    var symbol: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .problem: "xmark.octagon.fill"
        case .neutral: "minus.circle"
        case .paused: "pause.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .good: .green
        case .warning, .paused: .orange
        case .problem: .red
        case .neutral: .secondary
        }
    }

    // System green and orange alone are too pale for small text on light material.
    func ink(_ scheme: ColorScheme) -> Color {
        color.mix(with: .primary, by: scheme == .light ? 0.42 : 0.16)
    }
}

struct Reading: Equatable {
    let name: String
    let value: String
    let condition: Condition
}

struct CardReading: Equatable {
    let state: BarState
    let badge: String
    let subtitle: String
    let rows: [Reading]
    let checked: Date?
    let refreshing: Bool
    let failed: Bool

    static let checking = CardReading(state: .checking, badge: "Checking", subtitle: "Checking the helper…",
                                      rows: [], checked: nil, refreshing: true, failed: false)

    var condition: Condition {
        switch state {
        case .checking: .neutral
        case .unavailable: .problem
        case .attention: .warning
        case .fresh: .good
        }
    }

    var safeDetail: String { "Dashtouch · \(badge)\n\(subtitle)" }

    func showingSave(_ saving: Bool) -> Self {
        guard saving else { return self }
        return Self(state: .checking, badge: "Saving", subtitle: "Saving to Keychain…", rows: rows,
                    checked: checked, refreshing: true, failed: false)
    }
}

struct StatusPill: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    let condition: Condition

    var body: some View {
        Text(text).font(.caption.weight(.semibold))
            .foregroundStyle(condition.ink(scheme))
            .padding(.horizontal, UI.s).frame(height: UI.pillHeight)
            .background(condition.color.opacity(0.15), in: Capsule())
    }
}

struct ReadingValue: View {
    let reading: Reading

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: UI.xs) {
            Image(systemName: reading.condition.symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(reading.condition.color)
                .frame(width: UI.symbol).accessibilityHidden(true)
            Text(reading.value).lineLimit(2).multilineTextAlignment(.trailing)
        }
    }
}

struct StatusCard: View {
    @Environment(\.colorScheme) private var scheme
    let reading: CardReading
    let copy: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: UI.m) {
            HStack(alignment: .firstTextBaseline, spacing: UI.m) {
                Image(systemName: "touchid").frame(width: UI.symbol).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: UI.xxs) {
                    HStack(spacing: UI.s) {
                        Text("Dashtouch").font(.headline)
                        if reading.refreshing { ProgressView().controlSize(.small) }
                        Spacer(minLength: UI.xs)
                        StatusPill(text: reading.badge, condition: reading.condition)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: UI.xs) {
                        Text(reading.subtitle).font(.subheadline)
                            .foregroundStyle(reading.failed ? reading.condition.ink(scheme) : Color.secondary)
                            .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        if reading.failed {
                            Spacer(minLength: 0)
                            Button { copy(reading.safeDetail) } label: { Image(systemName: "doc.on.doc") }
                                .buttonStyle(.borderless).controlSize(.small).help("Copy")
                        }
                    }
                    if let time = reading.checked {
                        Text("Checked \(time.formatted(date: .omitted, time: .standard))")
                            .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            if !reading.rows.isEmpty {
                Divider()
                VStack(spacing: UI.xxs) {
                    ForEach(reading.rows, id: \.name) { item in
                        HStack(alignment: .firstTextBaseline, spacing: UI.m) {
                            Text(item.name).foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            ReadingValue(reading: item)
                        }.frame(minHeight: UI.row)
                    }
                }
            }
        }
        .font(.body).padding(.horizontal, UI.cardInset).padding(.vertical, UI.s)
        .frame(width: UI.cardWidth).fixedSize(horizontal: false, vertical: true)
    }
}
