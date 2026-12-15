import Foundation
import Security

protocol KeychainWriting: Sendable {
    func write(_ bytes: Data, for account: BoardAccount) async -> WriteOutcome
}

enum WriteOutcome: Sendable, Equatable {
    case saved, denied, cancelled, failed
}

enum PasswordRules {
    static func accepts(_ bytes: some BidirectionalCollection<UInt8>) -> Bool {
        (1...127).contains(bytes.count) && bytes.first != 32 && bytes.last != 32
            && bytes.allSatisfy { (32...126).contains($0) }
    }
}

// The opaque handle and dictionaries stay inside one synchronous actor turn.
protocol KeychainDriver: Sendable {
    func defaultKeychain() -> (OSStatus, AnyObject?)
    func update(_ query: [String: Any], _ changes: [String: Any]) -> OSStatus
    func add(_ attributes: [String: Any]) -> OSStatus
}

actor KeychainWriter: KeychainWriting {
    private let driver: any KeychainDriver

    init(driver: any KeychainDriver) {
        self.driver = driver
    }

    static func live() -> KeychainWriter {
        KeychainWriter(driver: SecurityDriver())
    }

    func write(_ bytes: Data, for account: BoardAccount) -> WriteOutcome {
        guard PasswordRules.accepts(bytes) else { return .failed }
        guard !Task.isCancelled else { return .cancelled }
        let (status, reference) = driver.defaultKeychain()
        guard status == errSecSuccess else { return outcome(status) }
        guard let reference else { return .failed }

        // An implicit search could update an item outside the default file-based store.
        let target: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "DashboardTouch",
            kSecAttrAccount as String: account.serial,
        ]
        var query = target
        query[kSecMatchSearchList as String] = [reference]
        guard !Task.isCancelled else { return .cancelled }
        let result = driver.update(query, [kSecValueData as String: bytes])
        guard result == errSecItemNotFound else { return outcome(result) }

        var attributes = target
        attributes[kSecUseKeychain as String] = reference
        attributes[kSecValueData as String] = bytes
        guard !Task.isCancelled else { return .cancelled }
        return outcome(driver.add(attributes))
    }

    private func outcome(_ status: OSStatus) -> WriteOutcome {
        switch status {
        case errSecSuccess: .saved
        case errSecUserCanceled: .cancelled
        case errSecAuthFailed, errSecInteractionNotAllowed: .denied
        default: .failed
        }
    }
}

private struct SecurityDriver: KeychainDriver {
    func defaultKeychain() -> (OSStatus, AnyObject?) {
        var reference: SecKeychain?
        let status = SecKeychainCopyDefault(&reference)
        return (status, reference)
    }

    func update(_ query: [String: Any], _ changes: [String: Any]) -> OSStatus {
        SecItemUpdate(query as CFDictionary, changes as CFDictionary)
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        SecItemAdd(attributes as CFDictionary, nil)
    }
}
