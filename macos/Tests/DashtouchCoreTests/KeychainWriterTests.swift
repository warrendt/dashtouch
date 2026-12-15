import Foundation
import Security
import Synchronization
import XCTest
@testable import DashtouchCore

private let destination = BoardAccount("Mock:Ab-c/7")!
private var entry: Data { Data("!  ~".utf8) }

private final class FakeDriver: KeychainDriver {
    enum Step { case resolve, update, add }
    private final class Handle: Sendable {}
    private let handle = Handle()
    private let history = Mutex<[Step]>([])
    private let status: [Step: OSStatus]
    private let missingHandle: Bool
    private let cancelAfter: Step?

    init(_ status: [Step: OSStatus] = [:], missingHandle: Bool = false, cancelAfter: Step? = nil) {
        self.status = status
        self.missingHandle = missingHandle
        self.cancelAfter = cancelAfter
    }

    var calls: [Step] { history.withLock { $0 } }

    private func record(_ step: Step) -> OSStatus {
        XCTAssertFalse(Thread.isMainThread)
        history.withLock { $0.append(step) }
        if cancelAfter == step { withUnsafeCurrentTask { $0?.cancel() } }
        return status[step] ?? errSecSuccess
    }

    func defaultKeychain() -> (OSStatus, AnyObject?) {
        (record(.resolve), missingHandle ? nil : handle)
    }

    private func checkTarget(_ item: [String: Any], extra: [CFString]) {
        let keys = [kSecClass, kSecAttrService, kSecAttrAccount] + extra
        XCTAssertTrue(Set(item.keys) == Set(keys.map { $0 as String }))
        XCTAssertTrue(item[kSecClass as String] as? String == kSecClassGenericPassword as String)
        XCTAssertTrue(item[kSecAttrService as String] as? String == "DashboardTouch")
        XCTAssertTrue(item[kSecAttrAccount as String] as? String == destination.serial)
    }

    func update(_ query: [String: Any], _ changes: [String: Any]) -> OSStatus {
        checkTarget(query, extra: [kSecMatchSearchList])
        let list = query[kSecMatchSearchList as String] as? [AnyObject]
        XCTAssertTrue(list?.count == 1 && list?.first === handle)
        XCTAssertTrue(Set(changes.keys) == [kSecValueData as String])
        XCTAssertTrue(changes[kSecValueData as String] as? Data == entry)
        return record(.update)
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        checkTarget(attributes, extra: [kSecUseKeychain, kSecValueData])
        XCTAssertTrue(attributes[kSecUseKeychain as String] as? Handle === handle)
        XCTAssertTrue(attributes[kSecValueData as String] as? Data == entry)
        return record(.add)
    }
}

@MainActor
final class KeychainWriterTests: XCTestCase {
    private func check(_ driver: FakeDriver, _ outcome: WriteOutcome, _ calls: [FakeDriver.Step],
                       cancelled: Bool = false) async {
        let writer = KeychainWriter(driver: driver)
        let task = Task {
            if cancelled { withUnsafeCurrentTask { $0?.cancel() } }
            return await writer.write(entry, for: destination)
        }
        let result = await task.value
        XCTAssertEqual(result, outcome)
        XCTAssertEqual(driver.calls, calls)
    }

    func testScopedUpdate() async {
        await check(FakeDriver(), .saved, [.resolve, .update])
    }

    func testOnlyRevalidatedAccountReachesScopedUpdate() async throws {
        let reads = Mutex(0)
        let client = StatusClient(readLink: { nil }, transport: { request in
            reads.withLock { $0 += 1 }
            XCTAssertTrue(request.httpMethod == "GET" && request.url?.path == "/api/status")
            XCTAssertNil(request.httpBody)
            XCTAssertTrue(request.allHTTPHeaderFields?.isEmpty ?? true)
            let status = #"{"board_serial":"Mock:Ab-c/7","connected":true,"sensor":"ok","paused":false,"fp_swap_reboot_required":false}"#
            return (Data(status.utf8), 200)
        })
        let account = try await client.resolve().get()
        let confirmed = try await client.resolve(expected: account).get()
        let driver = FakeDriver()
        let result = await KeychainWriter(driver: driver).write(entry, for: confirmed)
        XCTAssertEqual(result, .saved)
        XCTAssertEqual(reads.withLock { $0 }, 2)
        XCTAssertEqual(driver.calls, [.resolve, .update])
    }

    func testCreateOnlyAfterMiss() async {
        await check(FakeDriver([.update: errSecItemNotFound]), .saved, [.resolve, .update, .add])
    }

    func testTerminalFailures() async {
        await check(FakeDriver(missingHandle: true), .failed, [.resolve])
        await check(FakeDriver([.resolve: errSecItemNotFound]), .failed, [.resolve])
        let failures: [(OSStatus, WriteOutcome)] = [
            (errSecUserCanceled, .cancelled), (errSecAuthFailed, .denied),
            (errSecInteractionNotAllowed, .denied), (errSecDuplicateItem, .failed),
            (errSecParam, .failed),
        ]
        for (status, outcome) in failures {
            await check(FakeDriver([.resolve: status]), outcome, [.resolve])
            await check(FakeDriver([.update: status]), outcome, [.resolve, .update])
            await check(FakeDriver([.update: errSecItemNotFound, .add: status]), outcome,
                        [.resolve, .update, .add])
        }
    }

    func testCancellationAtEachBoundary() async {
        await check(FakeDriver(), .cancelled, [], cancelled: true)
        await check(FakeDriver(cancelAfter: .resolve), .cancelled, [.resolve])
        await check(FakeDriver([.update: errSecItemNotFound], cancelAfter: .update), .cancelled,
                    [.resolve, .update])
    }

    func testPrintableBoundaries() {
        XCTAssertTrue(PasswordRules.accepts(Data(repeating: 33, count: 1)))
        XCTAssertTrue(PasswordRules.accepts(Data(repeating: 126, count: 127)))
        XCTAssertTrue(PasswordRules.accepts(entry))
    }

    func testInvalidInputStopsBeforeResolution() async {
        let driver = FakeDriver()
        let writer = KeychainWriter(driver: driver)
        let invalid = ["", " ", " a", "a ", "a\0b", "a\tb", "a\nb", "\u{7f}", "é"]
        for bytes in invalid.map({ Data($0.utf8) }) + [Data(repeating: 33, count: 128)] {
            XCTAssertFalse(PasswordRules.accepts(bytes))
            let result = await writer.write(bytes, for: destination)
            XCTAssertEqual(result, .failed)
        }
        XCTAssertTrue(driver.calls.isEmpty)
    }
}
