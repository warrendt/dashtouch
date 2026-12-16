import XCTest
@testable import DashtouchCore

private actor StartupRecorder {
    private(set) var calls: [[String]] = []

    func record(_ invocation: HelperInvocation) {
        calls.append(invocation.arguments)
    }
}

@MainActor
final class AutostartServiceTests: XCTestCase {
    private let token = String(repeating: "ab01", count: 16)

    private var payload: String {
        #"{"runtime":"loaded","next_login":"off","pinned":true,"revision":"\#(token)"}"#
    }

    func testInertConstructionAndFixedOperations() async throws {
        let recorder = StartupRecorder()
        let data = Data(payload.utf8)
        let service = HelperAutostartService { operation in
            await recorder.record(operation)
            return (true, data)
        }
        let initial = await recorder.calls
        XCTAssertTrue(initial.isEmpty)
        let snapshot = try await service.inspect()
        XCTAssertEqual(snapshot, StartupSnapshot(runtime: .loaded, nextLogin: .off, pinned: true, revision: token))
        for enabled in [true, false] {
            let success = try await service.apply(enabled: enabled, revision: snapshot.revision)
            XCTAssertTrue(success)
        }
        let calls = await recorder.calls
        XCTAssertEqual(calls, [["agent-status"], ["install-agent", "--expect-revision", token],
                               ["uninstall-agent", "--expect-revision", token]])
    }

    func testInvalidRevisionNeverDispatched() async {
        let recorder = StartupRecorder()
        let service = HelperAutostartService { operation in
            await recorder.record(operation)
            return (true, Data())
        }
        for bad in ["", token.uppercased(), String(token.dropLast()), token + "\n", "g" + token.dropFirst()] {
            do {
                _ = try await service.apply(enabled: false, revision: bad)
                XCTFail("Invalid revision accepted")
            } catch {}
        }
        let calls = await recorder.calls
        XCTAssertTrue(calls.isEmpty)
    }

    func testStrictResponseAndTransportFailures() async throws {
        for invalid in [payload.replacingOccurrences(of: "loaded", with: "idle"),
                        payload.replacingOccurrences(of: "off", with: "yes"),
                        payload.replacingOccurrences(of: "true", with: "1"),
                        payload.replacingOccurrences(of: token, with: token.uppercased()),
                        "{}", "{\"extra\":0," + payload.dropFirst(),
                        "{\"runtime\":\"running\"," + payload.dropFirst(),
                        payload + String(repeating: " ", count: 8192)] {
            let service = HelperAutostartService { _ in (true, Data(invalid.utf8)) }
            do {
                _ = try await service.inspect()
                XCTFail("Invalid snapshot accepted")
            } catch {}
        }
        let data = Data(payload.utf8)
        let failed = HelperAutostartService { _ in (false, data) }
        let timedOut = HelperAutostartService { _ in throw URLError(.timedOut) }
        for service in [failed, timedOut] {
            do {
                _ = try await service.inspect()
                XCTFail("Failed inspection accepted")
            } catch {}
        }
        let success = try await failed.apply(enabled: true, revision: token)
        XCTAssertFalse(success)
    }

    func testSyntheticLocatorRequiresCanonicalLayoutAndDigest() throws {
        func locator(_ path: String, digest: String) throws -> HelperLocator {
            let text = #"{"path":"\#(path)","sha256":"\#(digest)"}"#
            return try HelperLocator.decode(Data(text.utf8))
        }
        let good = "/Synthetic Checkout/.venv/bin/dashtouch"
        XCTAssertEqual(try locator(good, digest: token).path, good)
        XCTAssertThrowsError(try locator(good, digest: token.uppercased()))
        for path in [".venv/bin/dashtouch", "/a/../b" + good, "/a/" + good, good + ".sh", "/bin/dashtouch"] {
            XCTAssertThrowsError(try locator(path, digest: token))
        }
    }
}
