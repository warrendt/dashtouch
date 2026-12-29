import Darwin
import Foundation

enum HelperRuntime: String, Decodable, Sendable { case running, loaded, unloaded, unknown }
enum NextLogin: String, Decodable, Sendable { case on, off, unknown }
enum HelperOwner: String, Decodable, Sendable { case bundled, checkout, foreign, none }

struct StartupSnapshot: Equatable, Sendable, Decodable {
    let runtime: HelperRuntime
    let nextLogin: NextLogin
    let pinned: Bool
    let revision: String
    let owner: HelperOwner

    enum CodingKeys: String, CodingKey {
        case runtime, nextLogin = "next_login", pinned, revision, owner
    }
}

extension StartupSnapshot {
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        runtime = try fields.decode(HelperRuntime.self, forKey: .runtime)
        nextLogin = try fields.decode(NextLogin.self, forKey: .nextLogin)
        pinned = try fields.decode(Bool.self, forKey: .pinned)
        revision = try fields.decode(String.self, forKey: .revision)
        owner = try fields.decode(HelperOwner.self, forKey: .owner)
        guard isDigest(revision) else { throw BridgeError.unavailable }
    }
}

protocol AutostartService: Sendable {
    func inspect() async throws -> StartupSnapshot
    func apply(enabled: Bool, revision: String) async throws -> Bool
    func switchAgent(revision: String) async throws -> Bool
}

private enum BridgeError: Error { case unavailable }

private func isDigest(_ value: String) -> Bool {
    value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}

// The status schema requires every field and has only scalar values. Count separators
// before decoding, since a keyed container silently collapses duplicate keys.
private func decodeFlat<T: Decodable>(_ type: T.Type, from data: Data, fields: Int) throws -> T {
    guard String(data: data, encoding: .utf8) != nil, !data.contains(0) else { throw BridgeError.unavailable }
    var quoted = false, escaped = false
    var count = 1
    for byte in data {
        if escaped { escaped = false }
        else if quoted && byte == 92 { escaped = true }
        else if byte == 34 { quoted.toggle() }
        else if !quoted && byte == 44 { count += 1 }
    }
    guard count == fields else { throw BridgeError.unavailable }
    return try JSONDecoder().decode(type, from: data)
}

enum HelperInvocation: Sendable {
    case status
    case change(enabled: Bool, revision: String)
    case switchAgent(revision: String)

    var arguments: [String] {
        switch self {
        case .status: ["agent-status"]
        case .switchAgent(let revision): ["switch-agent", "--expect-revision", revision]
        case let .change(enabled, revision):
            [enabled ? "install-agent" : "uninstall-agent", "--expect-revision", revision]
        }
    }
}

struct HelperAutostartService: AutostartService {
    typealias Response = (success: Bool, output: Data)
    private let invoke: @Sendable (HelperInvocation) async throws -> Response
    private static let outputLimit = 4096

    init(invoke: @escaping @Sendable (HelperInvocation) async throws -> Response) {
        self.invoke = invoke
    }

    static func live() -> Self {
        Self(trust: .bundled(), runner: run)
    }

    init(trust: HelperTrust, runner: @escaping @Sendable (URL, HelperInvocation) throws -> Response) {
        self.init { operation in
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(with: Result { try runner(trust.resolve(), operation) })
                }
            }
        }
    }

    func inspect() async throws -> StartupSnapshot {
        do {
            let result = try await invoke(.status)
            guard result.success, result.output.count <= Self.outputLimit else { throw BridgeError.unavailable }
            return try decodeFlat(StartupSnapshot.self, from: result.output, fields: 5)
        } catch { throw BridgeError.unavailable }
    }

    func apply(enabled: Bool, revision: String) async throws -> Bool {
        guard isDigest(revision) else { throw BridgeError.unavailable }
        return try await submit(.change(enabled: enabled, revision: revision))
    }

    func switchAgent(revision: String) async throws -> Bool {
        guard isDigest(revision) else { throw BridgeError.unavailable }
        return try await submit(.switchAgent(revision: revision))
    }

    private func submit(_ operation: HelperInvocation) async throws -> Bool {
        do {
            let result = try await invoke(operation)
            guard result.output.count <= Self.outputLimit else { throw BridgeError.unavailable }
            return result.success
        } catch { throw BridgeError.unavailable }
    }

    private static func run(_ executable: URL, _ operation: HelperInvocation) throws -> Response {
        let child = Process()
        child.executableURL = executable
        child.arguments = operation.arguments
        child.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        child.environment = ["PYTHONDONTWRITEBYTECODE": "1", "PYTHONNOUSERSITE": "1",
                             "HOME": NSHomeDirectory()]
        child.standardInput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        child.standardOutput = pipe
        let reader = pipe.fileHandleForReading
        defer { try? reader.close() }
        let fd = reader.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw BridgeError.unavailable }

        // A change can perform several four-second checks. Never block waiting
        // for EOF: an inherited writer could outlive the direct child.
        let deadline = DispatchTime.now() + .seconds(operation.isStatus ? 8 : 30)
        try child.run()
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while DispatchTime.now() < deadline {
            let size = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if size > 0 {
                guard output.count + size <= outputLimit else { break }
                output.append(contentsOf: buffer.prefix(size))
                continue
            }
            if size == 0 && !child.isRunning {
                return (child.terminationReason == .exit && child.terminationStatus == 0, output)
            }
            if size < 0 && errno != EAGAIN && errno != EINTR { break }
            Thread.sleep(forTimeInterval: 0.02)
        }
        if child.isRunning { child.terminate() }
        throw BridgeError.unavailable
    }
}

private extension HelperInvocation {
    var isStatus: Bool {
        if case .status = self { return true }
        return false
    }
}
