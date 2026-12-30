import Foundation

struct FingerSlot: Identifiable, Equatable, Sendable {
    let id: Int
    let label: String?
}

enum FingerStage: Equatable, Sendable {
    case idle, place, lift, second, enrolled(Int), failed, deleted(Int), deleteFailed(Int), unknown

    init(_ raw: String?) {
        // Earlier helpers kept the device's failure detail. Never display it.
        if raw?.hasPrefix("ENROLL_FAIL ") == true { self = .failed; return }
        switch raw {
        case "": self = .idle
        case "ENROLL_WAIT_FINGER_1": self = .place
        case "ENROLL_REMOVE_FINGER": self = .lift
        case "ENROLL_WAIT_FINGER_2": self = .second
        case "ENROLL_FAIL": self = .failed
        default:
            let parts = raw?.split(separator: " ", omittingEmptySubsequences: false) ?? []
            guard parts.count == 2, let id = Int(parts[1]), (1...200).contains(id),
                  parts[1] == String(id) else { self = .unknown; return }
            switch parts[0] {
            case "ENROLL_OK": self = .enrolled(id)
            case "DELETE_OK": self = .deleted(id)
            case "DELETE_FAIL": self = .deleteFailed(id)
            default: self = .unknown
            }
        }
    }
}

enum IdentifyStatus: Equatable, Sendable, Decodable {
    case unsupported, idle, waiting(UUID), matched(UUID, Int), noMatch(UUID)
    case unpaired(UUID), timeout(UUID), credentials(UUID)

    private enum Key: CodingKey { case id, state, slot }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        let id = try fields.decode(UUID.self, forKey: .id)
        switch try fields.decode(String.self, forKey: .state) {
        case "waiting" where !fields.contains(.slot): self = .waiting(id)
        case "no_match" where !fields.contains(.slot): self = .noMatch(id)
        case "unpaired" where !fields.contains(.slot): self = .unpaired(id)
        case "timeout" where !fields.contains(.slot): self = .timeout(id)
        case "credentials" where !fields.contains(.slot): self = .credentials(id)
        case "matched": self = .matched(id, try fields.decode(Int.self, forKey: .slot))
        default: throw BoardProblem.unavailable
        }
    }

    var busy: Bool { self != .unsupported && self != .idle }
}

struct FingerInventory: Equatable, Sendable {
    let slots: [FingerSlot]
    let capacity: Int?
    let sequence: Int?
    let stage: FingerStage
    var identify: IdentifyStatus = .unsupported

    var countText: String {
        if let capacity { return "\(slots.count) of \(capacity)" }
        return String(slots.count)
    }

    var freeSlot: Int? {
        guard let capacity, capacity > 0, slots.count < capacity else { return nil }
        let used = Set(slots.map(\.id))
        return (1...min(capacity, 200)).first { !used.contains($0) }
    }
}

extension FingerInventory: Decodable {
    private enum Keys: String, CodingKey { case slots_used, slots, cap, event_seq, enroll_stage, identify }
    private struct Entry: Decodable {
        let label: String?
        private enum Key: CodingKey { case label }

        init(from decoder: Decoder) throws {
            let raw = (try? decoder.singleValueContainer().decode(String.self))
                ?? (try? decoder.container(keyedBy: Key.self).decode(String.self, forKey: .label))
            label = raw?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? raw : nil
        }
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        if fields.contains(.identify) {
            identify = try fields.decodeIfPresent(IdentifyStatus.self, forKey: .identify) ?? .idle
        }
        let used = try fields.decode([Int].self, forKey: .slots_used)
        guard used.allSatisfy((1...200).contains) else { throw BoardProblem.unavailable }
        let entries = try? fields.decode([String: Entry].self, forKey: .slots)
        slots = Set(used).sorted().map { FingerSlot(id: $0, label: entries?[String($0)]?.label) }
        if let raw = try? fields.decode(String.self, forKey: .cap),
           raw.utf8.allSatisfy({ (48...57).contains($0) }), let n = Int(raw), n > 0 {
            capacity = min(n, 200)
        } else { capacity = nil }
        let seq = try? fields.decode(Int.self, forKey: .event_seq)
        sequence = seq.flatMap { $0 >= 0 ? $0 : nil }
        stage = FingerStage(try? fields.decode(String.self, forKey: .enroll_stage))
    }
}

enum FingerCommand: Equatable, Sendable {
    enum IdentifyAction: String, Sendable { case start, cancel }
    case identify(IdentifyAction, UUID)
    case enrol(Int), delete(Int), label(Int, String), pause(Bool)

    fileprivate func payload() throws -> (String, Data) {
        let path: String
        let body: [String: Any]
        switch self {
        case .identify(let action, let id):
            path = "identify"; body = ["action": action.rawValue, "id": id.uuidString]
        case .enrol(let id) where (1...200).contains(id):
            path = "enroll"; body = ["slot": id, "label": ""]
        case .delete(let id) where (1...200).contains(id):
            path = "delete"; body = ["slot": id]
        case .label(let id, let label) where (1...200).contains(id):
            guard (1...64).contains(label.unicodeScalars.count),
                  label == label.trimmingCharacters(in: .whitespacesAndNewlines),
                  label.rangeOfCharacter(from: .controlCharacters) == nil else { throw BoardProblem.unsupported }
            path = "label"; body = ["slot": id, "label": label]
        case .pause(let paused):
            path = "pause"; body = ["paused": paused]
        default: throw BoardProblem.unsupported
        }
        return (path, try JSONSerialization.data(withJSONObject: body))
    }
}

protocol FingerSession: Sendable {
    func status() async throws -> StatusSnapshot
    func send(_ command: FingerCommand) async throws
}

extension StatusClient {
    func beginFingerSession(port: Int) async throws -> any FingerSession {
        try await OperationSession(client: self, port: port, token: operationToken(port: port))
    }

    func operationToken(port: Int) async throws -> String {
        struct Authorization: Decodable { let token: String }
        guard try await discoveredPort() == port else { throw BoardProblem.changed }
        try Task.checkCancellation()
        let request = try Self.request(port: port, path: "token")
        guard let (data, code) = try? await transport(request), code == 200,
              let auth = try? JSONDecoder().decode(Authorization.self, from: data),
              (try? Self.conflictingKeys(data).contains("token")) == false,
              !auth.token.isEmpty, auth.token.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw BoardProblem.unavailable }
        return auth.token
    }
}

private struct OperationSession: FingerSession {
    let client: StatusClient
    let port: Int
    let token: String

    func status() async throws -> StatusSnapshot {
        guard let snapshot = try? await client.fetch(port: port) else { throw BoardProblem.unavailable }
        return snapshot
    }

    func send(_ command: FingerCommand) async throws {
        struct Receipt: Decodable { let ok: Bool }
        let (path, body) = try command.payload()
        var request = try StatusClient.request(port: port, path: path)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "X-DT-Token")
        try Task.checkCancellation()
        guard let (data, code) = try? await client.transport(request), code == 202,
              (try? JSONDecoder().decode(Receipt.self, from: data).ok) == true,
              (try? StatusClient.conflictingKeys(data).contains("ok")) == false
        else { throw BoardProblem.unavailable }
    }
}
