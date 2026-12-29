import Foundation

enum DeviceSetting: String, Sendable, CaseIterable {
    case idle_color, idle_style, press_enter, fp_swap

    var range: ClosedRange<Int> {
        switch self {
        case .idle_color: 0...7
        case .idle_style: 1...2
        case .press_enter, .fp_swap: 0...1
        }
    }
}

struct DeviceSettings: Decodable, Equatable, Sendable {
    let idle_color: Int
    let idle_style: Int
    let press_enter: Bool
    let fp_swap: Bool?

    subscript(_ key: DeviceSetting) -> Int? {
        switch key {
        case .idle_color: idle_color
        case .idle_style: idle_style
        case .press_enter: press_enter ? 1 : 0
        case .fp_swap: fp_swap.map { $0 ? 1 : 0 }
        }
    }
}

struct DeviceHealth: Decodable, Equatable, Sendable {
    let id: String
    let label: String
    let state: String
    let detail: String
    let fix: String
    var verified: Bool?
}

struct DeviceUpdate: Decodable, Equatable, Sendable {
    let checked: Bool
    var current: String?
    var latest: String?
    var update_available: Bool?
    var security: Bool?
    var headline: String?
    var url: String?
    var error: String?
}

struct DeviceEvent: Decodable, Equatable, Sendable {
    let t: Double
    let dir: String
    let text: String
}

struct DeviceDetails: Equatable, Sendable {
    var settings: DeviceSettings?
    var fw: String?
    var last_line: String?
    var health: [DeviceHealth] = []
    var last_update_check: DeviceUpdate?
    var diagnostics = false
}

extension DeviceDetails: Decodable {
    private enum Key: CodingKey { case settings, fw, last_line, health, last_update_check, diagnostics }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        if let values = try? fields.decode(DeviceSettings.self, forKey: .settings),
           DeviceSetting.idle_color.range.contains(values.idle_color),
           DeviceSetting.idle_style.range.contains(values.idle_style) { settings = values }
        fw = try? fields.decode(String.self, forKey: .fw)
        last_line = try? fields.decode(String.self, forKey: .last_line)
        health = (try? fields.decode([DeviceHealth].self, forKey: .health)) ?? []
        last_update_check = try? fields.decode(DeviceUpdate.self, forKey: .last_update_check)
        diagnostics = (try? fields.decode(Bool.self, forKey: .diagnostics)) == true
    }
}

extension StatusClient {
    private func call<T: Decodable>(_ path: String, port: Int, token: String,
                                    body: Data? = nil, code: Int = 200) async throws -> T {
        var request = try Self.request(port: port, path: path)
        if path == "check-update" { request.timeoutInterval = 8 }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        request.setValue(token, forHTTPHeaderField: "X-DT-Token")
        try Task.checkCancellation()
        let (data, response) = try await transport(request)
        guard response == code, data.count <= 512 * 1024,
              try Self.conflictingKeys(data).isEmpty else { throw BoardProblem.unavailable }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func verify(_ expected: StatusSnapshot, port: Int) async throws -> StatusSnapshot {
        guard try await discoveredPort() == port, case .success(let account) = expected.identity else {
            throw BoardProblem.changed
        }
        let current = try await fetch(port: port)
        guard current.identity == .success(account), !current.paused,
              !current.rebootRequired else { throw BoardProblem.changed }
        return current
    }

    func changeSetting(_ key: DeviceSetting, value: Int, expected: StatusSnapshot,
                       delay: @Sendable () async throws -> Void = { try await Task.sleep(for: .milliseconds(200)) }) async throws -> StatusSnapshot {
        struct Receipt: Decodable { let ok: Bool }
        guard let port = expected.originPort, key.range.contains(value),
              let settings = expected.device.settings, let previous = settings[key], previous != value,
              !expected.paused, !expected.rebootRequired else { throw BoardProblem.unsupported }
        let token = try await operationToken(port: port)
        let fresh = try await verify(expected, port: port)
        guard fresh.device.settings == settings else { throw BoardProblem.changed }
        let data = try JSONSerialization.data(withJSONObject: ["key": key.rawValue, "value": value])
        let receipt: Receipt = try await call("settings", port: port, token: token, body: data, code: 202)
        guard receipt.ok else { throw BoardProblem.unavailable }
        for _ in 0..<10 {
            try await delay()
            guard try await discoveredPort() == port else { throw BoardProblem.changed }
            let reading = try await fetch(port: port)
            guard reading.identity == fresh.identity else { throw BoardProblem.changed }
            if reading.device.settings?[key] == value && (key != .fp_swap || reading.rebootRequired) { return reading }
        }
        throw BoardProblem.unavailable
    }

    func activity(port: Int) async throws -> [DeviceEvent] {
        struct Events: Decodable { let events: [DeviceEvent] }
        let result: Events = try await call("log", port: port, token: operationToken(port: port))
        return Array(result.events.suffix(400))
    }

    func checkUpdate(port: Int) async throws -> DeviceUpdate {
        try await call("check-update", port: port, token: operationToken(port: port), body: Data("{}".utf8))
    }

    func diagnose(expected: StatusSnapshot) async throws -> Bool {
        struct Result: Decodable { let pong: Bool; let selftest: Bool }
        guard let port = expected.originPort, expected.device.diagnostics else { throw BoardProblem.unsupported }
        let token = try await operationToken(port: port)
        guard try await verify(expected, port: port).device.diagnostics else { throw BoardProblem.changed }
        let result: Result = try await call("diagnostics", port: port, token: token, body: Data("{}".utf8))
        return result.pong && result.selftest
    }
}
