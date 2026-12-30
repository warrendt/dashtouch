import Foundation
import Observation

enum RingColour: Int, CaseIterable {
    case off, red, blue, purple, green, yellow, cyan, white

    var name: String { String(describing: self).capitalized }

    var signal: String? {
        switch self {
        case .red: "No match or error"
        case .green: "Matched"
        case .yellow: "Can’t reach your Mac"
        case .cyan: "Lift your finger"
        case .white: "Reading"
        default: nil
        }
    }

    var warning: String? { signal.map { "\(name) also means “\($0)”. It may be hard to tell when the ring is ready." } }
}

struct RingReading {
    let colour: RingColour?
    let label: String

    static func current(_ status: StatusSnapshot?, failed: Bool) -> Self {
        if failed { return Self(colour: nil, label: "Status out of date") }
        guard let status else { return Self(colour: nil, label: "Checking board…") }
        guard status.connected, !status.portProblem else { return Self(colour: nil, label: status.deviceReading.value) }
        if status.rebootRequired { return Self(colour: .red, label: "Power cycle needed") }
        if status.sensor == "fail" { return Self(colour: .red, label: "Sensor not responding") }
        if status.unpaired || status.denial == "unsupported_focus" || status.denial == "credentials" || status.denial == "timeout" {
            return Self(colour: .yellow, label: status.detail)
        }
        if status.denial != nil || status.device.last_line == "ERR typing_stopped" {
            return Self(colour: .red, label: "Typing stopped. Check focus and clear any partial input.")
        }
        switch status.fingers?.stage {
        case .place: return Self(colour: .white, label: "Reading")
        case .lift: return Self(colour: .cyan, label: "Lift your finger")
        case .second: return Self(colour: .white, label: "Same finger again")
        default: break
        }
        switch status.device.last_line {
        case "TOUCH": return Self(colour: .white, label: "Reading")
        case "TYPED": return Self(colour: .green, label: "Last touch: matched")
        case "NO_MATCH": return Self(colour: .red, label: "Last touch: no match")
        case "ERR helper_timeout", "ERR bad_response": return Self(colour: .yellow, label: "Can’t reach your Mac")
        default: break
        }
        if status.paused { return Self(colour: nil, label: "Typing paused") }
        guard status.sensor == "ok", let settings = status.device.settings,
              let colour = RingColour(rawValue: settings.idle_color) else { return Self(colour: nil, label: "Ring unknown") }
        return Self(colour: colour, label: "Ready · \(colour.name)")
    }
}

@MainActor @Observable final class DeviceModel {
    struct Change {
        let key: DeviceSetting
        let value: Int
        let expected: StatusSnapshot
    }

    private(set) var pending: Change?
    private(set) var saving: DeviceSetting?
    private(set) var message: String?

    func blocker(_ store: StatusStore) -> String? {
        if store.failed { return "Refresh failed. Check the helper and refresh before editing." }
        guard let status = store.snapshot else { return "Waiting for board settings…" }
        guard status.connected, !status.portProblem else { return status.detail }
        if status.rebootRequired { return "Unplug and reconnect the board, then check the sensor in Checkup." }
        if status.paused { return "Resume typing before editing settings." }
        switch status.fingers?.stage {
        case .place, .lift, .second: return "Finish enrollment before editing settings."
        default: break
        }
        guard status.device.settings != nil else { return "Settings unavailable. Refresh or check firmware support." }
        guard case .success = status.identity, status.originPort != nil, store.deviceClient != nil else {
            return "Read only. Refresh to verify the board and helper."
        }
        return nil
    }

    func preview(_ key: DeviceSetting, _ value: Int, _ store: StatusStore) {
        guard !store.deviceBusy, blocker(store) == nil, pending == nil, key.range.contains(value),
              let status = store.snapshot, let settings = status.device.settings,
              let old = settings[key], old != value, key != .idle_style || settings.idle_color != 0 else { return }
        message = nil
        pending = Change(key: key, value: value, expected: status)
    }

    func cancel() { pending = nil }

    func confirm(_ store: StatusStore) async {
        guard let change = pending else { return }
        pending = nil
        guard !store.deviceBusy, blocker(store) == nil, let client = store.deviceClient,
              let status = store.snapshot, status.identity == change.expected.identity,
              status.originPort == change.expected.originPort, status.device.settings == change.expected.device.settings else {
            message = "Board status changed. Refresh and review the setting again."
            return
        }
        store.deviceBusy = true
        saving = change.key
        defer { store.deviceBusy = false; saving = nil }
        do {
            let verified = try await client.changeSetting(change.key, value: change.value, expected: change.expected)
            guard store.snapshot?.identity == verified.identity, store.snapshot?.originPort == verified.originPort else {
                throw BoardProblem.changed
            }
            store.accept(verified)
            message = verified.rebootRequired ? nil : "Change verified on the board."
        } catch {
            message = "Couldn’t verify the change. Refresh and check the board setting before trying again."
            store.refresh()
        }
    }
}
