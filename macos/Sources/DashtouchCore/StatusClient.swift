import Darwin
import Foundation

struct BoardAccount: Sendable, Hashable {
    let serial: String

    init?(_ serial: String) {
        guard (1...64).contains(serial.utf8.count), !serial.hasPrefix(" "), !serial.hasSuffix(" "),
              serial.utf8.allSatisfy({ (32...126).contains($0) }) else { return nil }
        self.serial = serial
    }
}

enum BoardProblem: Error, Equatable {
    case unavailable, disconnected, ambiguous, missing, unsupported, changed, expired
}

typealias BoardIdentity = Result<BoardAccount, BoardProblem>

enum HelperResponseError: Error {
    case invalidStatus
    static let guidance = "Invalid helper response. Check General → Check Status, then refresh."
}

struct StatusSnapshot: Decodable, Sendable, Equatable {
    let connected: Bool
    let portProblem: Bool
    let sensor: String
    let paused: Bool
    let rebootRequired: Bool
    let gate: Bool
    let denial: String?
    let sensorState: String?
    var boardSerial: BoardAccount?
    var identityProblem: BoardProblem?
    var fingers: FingerInventory?
    var originPort: Int?
    var device = DeviceDetails()
    var pairingIssue: String?
    var preferredBoard = false
    var unpaired: Bool { connected && !portProblem && (pairingIssue == "mismatch" || denial == "unpaired") }
    // The helper's health row is based on file existence, not registration.
    var loginPlistPresent: Bool?

    var identity: BoardIdentity {
        if portProblem || identityProblem == .ambiguous { return .failure(.ambiguous) }
        guard connected else { return .failure(.disconnected) }
        if let identityProblem { return .failure(identityProblem) }
        guard let boardSerial else { return .failure(.missing) }
        return .success(boardSerial)
    }
}

extension StatusSnapshot {
    private struct Health: Decodable {
        let id: String
        let ok: Bool?
        let state: String

        var reading: String {
            switch state {
            case "ok" where ok == true: "ok"
            case "warn", "bad", "off": state
            default: "unknown"
            }
        }
    }

    private enum Keys: String, CodingKey {
        case connected, sensor, paused, gate, health
        case portProblem = "port_problem"
        case rebootRequired = "fp_swap_reboot_required"
        case denial = "match_denial"
        case boardSerial = "board_serial"
        case pairingIssue = "pairing_issue", failures = "hmac_failures"
        case preferredBoard = "preferred_board"
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        connected = try fields.decode(Bool.self, forKey: .connected)
        portProblem = try fields.decodeIfPresent(String.self, forKey: .portProblem)?.isEmpty == false
        preferredBoard = try fields.decodeIfPresent(Bool.self, forKey: .preferredBoard) ?? false
        let raw = try fields.decode(String.self, forKey: .sensor)
        sensor = ["ok", "fail"].contains(raw) ? raw : "unknown"
        paused = try fields.decode(Bool.self, forKey: .paused)
        rebootRequired = try fields.decode(Bool.self, forKey: .rebootRequired)
        gate = fields.contains(.gate) ? try fields.decode(Bool.self, forKey: .gate) : false
        denial = try fields.decodeIfPresent(String.self, forKey: .denial).map { code in
            let allowed = ["secure_input_off", "unsupported_focus", "unavailable", "paused", "stopped", "unpaired", "credentials", "timeout"]
            return allowed.contains(code) ? code : "unknown"
        }
        let health = try fields.decodeIfPresent([Health].self, forKey: .health) ?? []
        let sensors = health.filter { $0.id == "sensor" }
        sensorState = sensors.count > 1 ? "unknown" : sensors.first?.reading
        let startup = health.filter { $0.id == "autostart" }
        if startup.count == 1 {
            switch startup[0].state {
            case "ok": loginPlistPresent = true
            case "off": loginPlistPresent = false
            default: break
            }
        }
        fingers = try? FingerInventory(from: decoder)
        device = try DeviceDetails(from: decoder)
        if fields.contains(.pairingIssue) {
            let issue = try fields.decodeIfPresent(String.self, forKey: .pairingIssue)
            if issue == "mismatch" || issue == "timeout" { pairingIssue = issue }
        } else if (try fields.decodeIfPresent(Int.self, forKey: .failures) ?? 0) > 0 {
            // 0.1.1 reports rejected signatures but leaves Identify waiting.
            pairingIssue = "mismatch"
        }
        if fields.contains(.boardSerial), try !fields.decodeNil(forKey: .boardSerial) {
            let serial = try? fields.decode(String.self, forKey: .boardSerial)
            boardSerial = serial.flatMap(BoardAccount.init)
            if boardSerial == nil { identityProblem = .unsupported }
        }
    }
}

struct StatusClient: Sendable {
    typealias LinkReader = @Sendable () async throws -> String?
    let readLink: LinkReader
    let transport: @Sendable (URLRequest) async throws -> (Data, Int)

    static func live() -> StatusClient {
        StatusClient(readLink: publishedLink, transport: requestStatus)
    }

    static func decode(_ data: Data) throws -> StatusSnapshot {
        var status = try JSONDecoder().decode(StatusSnapshot.self, from: data)
        let conflicts = try conflictingKeys(data)
        if !conflicts.isDisjoint(with: ["pairing_issue", "hmac_failures", "match_denial", "preferred_board"]) {
            throw HelperResponseError.invalidStatus
        }
        if !conflicts.isDisjoint(with: ["settings", "diagnostics", "health", "fw", "last_update_check"]) {
            status.device = DeviceDetails()
        }
        if !conflicts.isDisjoint(with: ["board_serial", "connected", "port_problem"]) {
            status.boardSerial = nil
            status.identityProblem = .ambiguous
        }
        if status.identityProblem == .ambiguous || !conflicts.isDisjoint(with:
            ["slots_used", "slots", "cap", "event_seq", "enroll_stage", "paused", "identify"]) {
            status.fingers = nil
        }
        return status
    }

    // JSONDecoder can collapse duplicate object keys. Walk only the top-level
    // key tokens of the already validated UTF-8 payload, never nested labels.
    static func conflictingKeys(_ data: Data) throws -> Set<String> {
        guard !data.contains(0) else { return ["board_serial", "token", "ok"] }
        var seen = Set<String>()
        var conflicts = Set<String>()
        var key = ""
        var depth = 0
        var start: Int?
        var escaped = false
        var keyExpected = false
        for index in data.indices {
            let byte = data[index]
            if let opening = start {
                if escaped { escaped = false; continue }
                if byte == 92 { escaped = true; continue } // backslash
                guard byte == 34 else { continue }
                start = nil
                if depth == 1 && keyExpected {
                    key = try JSONDecoder().decode(String.self, from: data[opening...index])
                    if !seen.insert(key).inserted { conflicts.insert(key) }
                    keyExpected = false
                }
            } else {
                switch byte {
                case 34: start = index
                case 123, 91: depth += 1; keyExpected = depth == 1 // { or [
                case 125, 93: depth -= 1 // } or ]
                case 44: keyExpected = depth == 1 // comma
                case 46, 69, 101: // JSONDecoder accepts integral floats as Int
                    if (key == "slots_used" || key == "event_seq"), index > data.startIndex,
                       (48...57).contains(data[index - 1]) { conflicts.insert(key) }
                default: break
                }
            }
        }
        return conflicts
    }

    // An independent status request, never a cached or coalesced menu reading.
    func resolve(expected: BoardAccount? = nil) async -> BoardIdentity {
        guard let status = try? await fetch() else { return .failure(.unavailable) }
        if let expected, case .success(let current) = status.identity, current != expected {
            return .failure(.changed)
        }
        return status.identity
    }

    func fetch() async throws -> StatusSnapshot {
        try await fetch(port: discoveredPort())
    }

    func discoveredPort() async throws -> Int {
        try await readLink().map(Self.validatedPort) ?? 3274
    }

    static func request(port: Int, path: String) throws -> URLRequest {
        guard (1...65535).contains(port) else { throw URLError(.badURL) }
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = port
        components.path = "/api/" + path
        guard let url = components.url else { throw URLError(.badURL) }
        return URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2)
    }

    func fetch(port: Int) async throws -> StatusSnapshot {
        let (body, status) = try await transport(Self.request(port: port, path: "status"))
        guard status == 200, !body.isEmpty, body.count <= 512 * 1024,
              var snapshot = try? Self.decode(body) else { throw HelperResponseError.invalidStatus }
        snapshot.originPort = port
        return snapshot
    }

    private static func validatedPort(_ link: String) throws -> Int {
        let prefix = "http://127.0.0.1:"
        let origin = link.hasSuffix("\n") ? link.dropLast() : link[...]
        let digits = origin.dropFirst(prefix.count).dropLast()
        guard origin.hasPrefix(prefix), origin.hasSuffix("/"),
              digits.utf8.allSatisfy({ (48...57).contains($0) }),
              let port = Int(digits), (1...65535).contains(port),
              URLComponents(string: String(origin))?.port == port else { throw URLError(.badURL) }
        return port
    }

    private static func publishedLink() throws -> String? {
        let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".dashtouch/webui-url")
        let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw URLError(.cannotOpenFile)
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              (1..<128).contains(info.st_size) else { throw URLError(.cannotOpenFile) }
        let fileHandle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try fileHandle.read(upToCount: 128), data.count == info.st_size,
              data.allSatisfy({ $0 < 128 }) else { throw URLError(.badURL) }
        return String(decoding: data, as: UTF8.self)
    }

    private static func requestStatus(_ request: URLRequest) async throws -> (Data, Int) {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForResource = request.timeoutInterval
        let session = URLSession(configuration: config, delegate: StatusDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (body, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (body, http.statusCode)
    }
}

final class StatusDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        (.cancelAuthenticationChallenge, nil)
    }
}
