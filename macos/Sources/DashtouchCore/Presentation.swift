import Foundation

enum PairingAdvice {
    static let title = "This board isn't paired with this Mac"
    static let fix = "Plug in the paired board or see Advanced → Pair this board."
    static let message = title + ". " + fix
    static let focus = "Clear any partial input. Focus the unlock field in locked Passwords or a supported secure login prompt."
    static let timeout = "The helper timed out. Check the connection and try again."
    static let credentials = "Keychain unavailable. Check access and setup on this Mac."
}

extension StatusSnapshot {
    var usedBoardPreference: Bool { preferredBoard && connected && !portProblem && !unpaired }

    var enrolledReading: Reading {
        guard connected, !portProblem, let fingers else {
            return Reading(name: "Enrolled", value: "Unknown", condition: .neutral)
        }
        return Reading(name: "Enrolled", value: fingers.countText, condition: .good)
    }

    var deviceReading: Reading {
        if portProblem { return Reading(name: "Device", value: "Multiple boards", condition: .warning) }
        if usedBoardPreference { return Reading(name: "Device", value: "Previously paired board", condition: .good) }
        return Reading(name: "Device", value: connected ? "Connected" : "Not connected",
                       condition: connected ? .good : .warning)
    }

    var sensorReading: Reading {
        func result(_ value: String, _ condition: Condition) -> Reading {
            Reading(name: "Sensor", value: value, condition: condition)
        }
        guard connected, !portProblem else { return result("Not checked", .neutral) }
        if rebootRequired || sensorState == "warn" { return result("Power cycle needed", .warning) }
        if sensor == "fail" || sensorState == "bad" { return result("Not responding", .problem) }
        if sensor == "ok", sensorState == "ok" { return result("Responding", .good) }
        return result("Unknown", .neutral)
    }

    var typingReading: Reading {
        func result(_ value: String, _ condition: Condition) -> Reading {
            Reading(name: "Typing", value: value, condition: condition)
        }
        guard connected, !portProblem else { return result("Unavailable", .neutral) }
        if unpaired { return result("Not paired", .problem) }
        if paused { return result("Paused", .paused) }
        if let denial {
            let reason = switch denial {
            case "secure_input_off": "Secure input off"
            case "unsupported_focus": "Unsupported window"
            case "unavailable": "Focus unverified"
            case "paused": "Blocked while paused"
            case "stopped": "Interrupted"
            case "credentials": "Keychain unavailable"
            case "timeout": "Response timed out"
            default: "Last attempt blocked"
            }
            return result(reason, .warning)
        }
        return gate ? result("Chunk checks supported", .good) : result("Chunk checks unconfirmed", .warning)
    }

    var detail: String {
        if portProblem { return "Multiple ESP32-S3 boards. Connect just the paired one and use Identify once." }
        if !connected { return "Connect the board, then refresh." }
        if unpaired { return PairingAdvice.message }
        if paused { return "Matching is paused while you edit a name." }
        if denial == "unsupported_focus" { return PairingAdvice.focus }
        if denial == "credentials" { return PairingAdvice.credentials }
        if denial == "timeout" { return PairingAdvice.timeout }
        if denial != nil { return "Check focus and clear any partial input." }
        if rebootRequired || sensorState == "warn" { return "Reconnect power to check the sensor." }
        if sensorReading.condition == .problem { return "Check the sensor wiring, then refresh." }
        if sensorReading.condition != .good { return "Waiting for a sensor reading." }
        if !gate { return "The board hasn’t confirmed chunk checks." }
        if usedBoardPreference { return "Multiple boards detected. Using the previously paired board." }
        return "The helper is running on this Mac."
    }
}

extension CardReading {
    static func make(snapshot: StatusSnapshot?, checked: Date?, refreshing: Bool, failed: Bool,
                     now: Date = Date()) -> Self {
        guard let snapshot else {
            if !failed { return .checking }
            return Self(state: .unavailable, badge: "Unavailable", subtitle: "Helper unavailable. Start it, then refresh.",
                        rows: [], checked: nil, refreshing: refreshing, failed: true)
        }
        var rows = [snapshot.deviceReading, snapshot.sensorReading, snapshot.typingReading]
        let healthy = rows.allSatisfy { $0.condition == .good }
        rows.append(snapshot.enrolledReading)
        var subtitle = snapshot.detail
        if failed {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .abbreviated
            let age = checked.map { formatter.localizedString(for: $0, relativeTo: now) } ?? "earlier"
            subtitle = "Refresh failed. Showing results from \(age)."
        }
        return Self(state: !failed && healthy ? .fresh : .attention,
                    badge: failed ? "Stale" : healthy ? "Online" : "Attention",
                    subtitle: subtitle, rows: rows, checked: checked, refreshing: refreshing, failed: failed)
    }
}

extension StatusStore {
    var loginHint: Bool? { failed ? nil : snapshot?.loginPlistPresent }

    var reading: CardReading {
        var card = CardReading.make(snapshot: snapshot, checked: lastSuccess, refreshing: isRefreshing, failed: failed)
        if invalidStatus {
            card = CardReading(state: .unavailable, badge: "Check helper", subtitle: HelperResponseError.guidance,
                               rows: [], checked: nil, refreshing: isRefreshing, failed: true)
        }
        guard !card.rows.isEmpty || startup.snapshot != nil || startup.applying else { return card }
        let rows = card.rows + [startup.loginReading(hint: loginHint)]
        if startup.applying {
            return CardReading(state: .checking, badge: "Updating", subtitle: "Updating startup…",
                               rows: rows, checked: card.checked, refreshing: true, failed: false)
        }
        return CardReading(state: card.state, badge: card.badge, subtitle: card.subtitle, rows: rows,
                           checked: card.checked, refreshing: card.refreshing, failed: card.failed)
    }
}
