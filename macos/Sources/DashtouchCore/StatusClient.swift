import Darwin
import Foundation

struct StatusSnapshot: Decodable, Sendable, Equatable {
    let connected: Bool
    let portProblem: Bool
    let sensor: String
    let paused: Bool
    let rebootRequired: Bool
    let gate: Bool
    let denial: String?
    let sensorState: String?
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
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        connected = try fields.decode(Bool.self, forKey: .connected)
        portProblem = try fields.decodeIfPresent(String.self, forKey: .portProblem)?.isEmpty == false
        let raw = try fields.decode(String.self, forKey: .sensor)
        sensor = ["ok", "fail"].contains(raw) ? raw : "unknown"
        paused = try fields.decode(Bool.self, forKey: .paused)
        rebootRequired = try fields.decode(Bool.self, forKey: .rebootRequired)
        gate = fields.contains(.gate) ? try fields.decode(Bool.self, forKey: .gate) : false
        denial = try fields.decodeIfPresent(String.self, forKey: .denial).map { code in
            let allowed = ["secure_input_off", "unsupported_focus", "unavailable", "paused", "stopped"]
            return allowed.contains(code) ? code : "unknown"
        }
        let health = try fields.decodeIfPresent([Health].self, forKey: .health) ?? []
        let sensors = health.filter { $0.id == "sensor" }
        sensorState = sensors.count > 1 ? "unknown" : sensors.first?.reading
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
        try JSONDecoder().decode(StatusSnapshot.self, from: data)
    }

    func fetch() async throws -> StatusSnapshot {
        let port = try await readLink().map(Self.validatedPort) ?? 3274
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = port
        components.path = "/api/status"
        guard let url = components.url else { throw URLError(.badURL) }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2)
        let (body, status) = try await transport(request)
        guard status == 200 else { throw URLError(.badServerResponse) }
        return try Self.decode(body)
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
        config.timeoutIntervalForResource = 2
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
