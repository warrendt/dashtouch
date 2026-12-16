import Darwin
import Foundation
import Security

struct HelperTrust: Sendable {
    enum Role: String, Sendable {
        case host = "com.dashtouch.menubar"
        case helper = "com.dashtouch.helper"
    }

    struct Signature: Sendable {
        let identifier: String
        let team: String
        let main: URL
    }

    struct Node: Sendable {
        let mode: mode_t
        let trustedOwner: Bool
        let executable: Bool
    }

    private enum Failure: Error { case untrusted }
    let host: URL
    let node: @Sendable (URL) throws -> Node
    let validate: @Sendable (URL, Role) throws -> Signature

    static func bundled() -> Self {
        Self(host: Bundle.main.bundleURL, node: readNode, validate: validateCode)
    }

    static func verifiedHostTeam() throws -> String {
        try bundled().hostTeam()
    }

    private func hostTeam() throws -> String {
        guard host.isFileURL, host.pathExtension == "app" else { throw Failure.untrusted }
        try check(host)
        let main = host.appendingPathComponent("Contents/MacOS/Dashtouch", isDirectory: false)
        try check(main, file: true)
        return try team(of: host, role: .host, main: main)
    }

    func resolve() throws -> URL {
        let expectedTeam = try hostTeam()
        var bundle = host
        for component in ["Contents", "Helpers", "DashtouchHelper.app"] {
            bundle.appendPathComponent(component, isDirectory: true)
            try check(bundle)
        }
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        try check(contents)
        let directory = contents.appendingPathComponent("MacOS", isDirectory: true)
        try check(directory)
        let main = directory.appendingPathComponent("dashtouch", isDirectory: false)
        try check(main, file: true)
        guard try team(of: bundle, role: .helper, main: main) == expectedTeam else { throw Failure.untrusted }
        return main
    }

    private func team(of bundle: URL, role: Role, main: URL) throws -> String {
        let signature = try validate(bundle, role)
        guard signature.identifier == role.rawValue, !signature.team.isEmpty,
              signature.main.isFileURL, signature.main.path == main.path else { throw Failure.untrusted }
        return signature.team
    }

    private func check(_ url: URL, file: Bool = false) throws {
        let item = try node(url)
        let kind = file ? mode_t(Darwin.S_IFREG) : mode_t(Darwin.S_IFDIR)
        guard item.mode & mode_t(Darwin.S_IFMT) == kind, item.trustedOwner,
              item.mode & 0o6022 == 0, item.executable else { throw Failure.untrusted }
    }

    private static func readNode(_ url: URL) throws -> Node {
        // Reject links anywhere on the route, including ancestors outside the bundle.
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw Failure.untrusted }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw Failure.untrusted }
        return Node(mode: info.st_mode, trustedOwner: info.st_uid == 0 || info.st_uid == geteuid(),
                    executable: access(url.path, X_OK) == 0)
    }

    private static func validateCode(_ bundle: URL, role: Role) throws -> Signature {
        // Apple Developer ID intermediate and Developer ID Application leaf markers.
        let policy = """
        anchor apple generic and identifier "\(role.rawValue)" and
        certificate 1[field.1.2.840.113635.100.6.2.6] exists and
        certificate leaf[field.1.2.840.113635.100.6.1.13] exists
        """
        var parsed: SecRequirement?
        guard SecRequirementCreateWithString(policy as CFString, [], &parsed) == errSecSuccess,
              let requirement = parsed else { throw Failure.untrusted }

        var code: SecStaticCode?
        switch role {
        case .host:
            // Bind the team to this running image, not just an app now occupying its path.
            var current: SecCode?
            guard SecCodeCopySelf([], &current) == errSecSuccess, let current,
                  SecCodeCheckValidity(current, [], requirement) == errSecSuccess,
                  SecCodeCopyStaticCode(current, [], &code) == errSecSuccess else { throw Failure.untrusted }
        case .helper:
            guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess else {
                throw Failure.untrusted
            }
        }

        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures)
        var information: CFDictionary?
        guard let code, SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation),
                                            &information) == errSecSuccess,
              let fields = information as? [String: Any],
              let identifier = fields[kSecCodeInfoIdentifier as String] as? String,
              let team = fields[kSecCodeInfoTeamIdentifier as String] as? String,
              let main = fields[kSecCodeInfoMainExecutable as String] as? URL else { throw Failure.untrusted }
        return Signature(identifier: identifier, team: team, main: main)
    }
}
