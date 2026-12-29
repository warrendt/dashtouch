import XCTest
import Synchronization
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
        #"{"runtime":"loaded","next_login":"off","pinned":true,"revision":"\#(token)","owner":"bundled"}"#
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
        let observed = try? await service.inspect()
        let snapshot = try XCTUnwrap(observed, "Expected a verified five-field status")
        XCTAssertEqual(snapshot, StartupSnapshot(runtime: .loaded, nextLogin: .off, pinned: true, revision: token, owner: .bundled))
        for enabled in [true, false] {
            let success = try await service.apply(enabled: enabled, revision: snapshot.revision)
            XCTAssertTrue(success)
        }
        let switched = try await service.switchAgent(revision: token)
        XCTAssertTrue(switched)
        let calls = await recorder.calls
        XCTAssertEqual(calls, [["agent-status"], ["install-agent", "--expect-revision", token],
                               ["uninstall-agent", "--expect-revision", token],
                               ["switch-agent", "--expect-revision", token]])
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
            do {
                _ = try await service.switchAgent(revision: bad)
                XCTFail("Invalid switch revision accepted")
            } catch {}
        }
        let calls = await recorder.calls
        XCTAssertTrue(calls.isEmpty)
    }

    func testStrictResponseAndTransportFailures() async throws {
        for invalid in [payload.replacingOccurrences(of: "loaded", with: "idle"),
                        payload.replacingOccurrences(of: "bundled", with: "local"),
                        payload.replacingOccurrences(of: ",\"owner\":\"bundled\"", with: ""),
                        "{\"owner\":\"checkout\"," + payload.dropFirst(),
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

    func testMovedBundleAndReplacementBetweenCalls() async throws {
        for root in ["/Applications/Fixture.app", "/Synthetic Folder/Renamed.app"] {
            let fixture = TrustFixture(root: root)
            let service = fixture.service(output: Data(payload.utf8))
            XCTAssertEqual(fixture.events.withLock { $0 }, [])
            let snapshot = try await service.inspect()
            XCTAssertEqual(snapshot.revision, token)
            fixture.fault.withLock { $0 = .otherTeam }
            do {
                _ = try await service.switchAgent(revision: snapshot.revision)
                XCTFail("Replaced helper accepted")
            } catch {}
            XCTAssertEqual(fixture.events.withLock { $0 }, [
                root, fixture.bundle, fixture.executable + " agent-status", root, fixture.bundle
            ])
        }
    }

    func testUntrustedBundleNeverReachesRunner() async {
        for fault in TrustFixture.Fault.allCases {
            let fixture = TrustFixture(root: "/Synthetic/Fixture.app")
            fixture.fault.withLock { $0 = fault }
            let service = fixture.service(output: Data(payload.utf8))
            do {
                _ = try await service.inspect()
                XCTFail("Accepted \(fault)")
            } catch {}
            for enabled in [true, false] {
                do {
                    _ = try await service.apply(enabled: enabled, revision: token)
                    XCTFail("Accepted \(fault)")
                } catch {}
            }
            XCTAssertTrue(fixture.events.withLock { $0.allSatisfy { $0.hasSuffix(".app") } }, "\(fault)")
        }
    }

    func testInstalledLoginIsLazyIndependentAndRevalidatesBeforeMutation() async throws {
        let fixture = TrustFixture(root: "/Applications/Dashtouch.app")
        let item = FakeMenuLogin()
        fixture.fault.withLock { $0 = .unsignedHost }
        let login = VerifiedLoginItem(item: item, trust: fixture.trust)
        let model = AutostartModel(service: fixture.service(output: Data(payload.utf8)), application: login)
        XCTAssertTrue(fixture.events.withLock { $0.isEmpty })
        XCTAssertEqual(item.operations, 0)
        fixture.fault.withLock { $0 = .missing } // Only the nested helper is missing.
        for state in [AppLoginState.on, .off, .approval, .unexpected, .notFound] {
            item.observed = state
            model.check()
            await model.work?.value
            XCTAssertEqual(model.appState, state)
            XCTAssertNil(model.snapshot)
            XCTAssertEqual(model.appAvailable, state == .on || state == .off)
        }
        XCTAssertEqual(item.mutations, 0)
        model.reviewApplication(enable: true)
        XCTAssertNotNil(model.preview)
        model.confirm()
        await model.work?.value
        XCTAssertEqual(model.result, .appChanged)
        XCTAssertEqual(item.mutations, 1)
        for fault in [TrustFixture.Fault.unsignedHost, .wrongHost, .emptyTeam, .substitutedHost, .foreignOwner,
                      .hostLink, .hostWritable, .hostSetID, .hostNonExecutable] {
            fixture.fault.withLock { $0 = fault }
            XCTAssertEqual(login.status(), .untrusted, "\(fault)")
            XCTAssertThrowsError(try login.register())
            XCTAssertThrowsError(try login.unregister())
        }
        XCTAssertEqual(item.mutations, 1)
    }
}

private final class TrustFixture: Sendable {
    enum Fault: Error, CaseIterable {
        case missing, linkedDirectory, linkedExecutable, writable, foreignOwner, nonExecutable, setID
        case unsignedHost, adHocHelper, invalidSignature, wrongHost, wrongHelper, emptyTeam, otherTeam
        case substitutedHost, substitutedMain
        case hostLink, hostWritable, hostSetID, hostNonExecutable
    }

    let root: String
    var bundle: String { root + "/Contents/Helpers/DashtouchHelper.app" }
    var executable: String { bundle + "/Contents/MacOS/dashtouch" }
    let fault = Mutex<Fault?>(nil)
    let events = Mutex<[String]>([])

    init(root: String) { self.root = root }

    var trust: HelperTrust {
        HelperTrust(host: URL(fileURLWithPath: root, isDirectory: true), node: { [self] url in
            let problem = fault.withLock { $0 }
            let file = url.path == executable || url.path == root + "/Contents/MacOS/Dashtouch"
            if url.path == executable && problem == .missing { throw Fault.missing }
            var mode: mode_t = file ? 0o100755 : 0o40755
            if url.path == root && problem == .hostWritable { mode |= 0o020 }
            if url.path == root + "/Contents/MacOS/Dashtouch" {
                if problem == .hostLink { mode = 0o120755 }
                if problem == .hostSetID { mode |= 0o4000 }
                if problem == .hostNonExecutable { return .init(mode: mode, trustedOwner: true, executable: false) }
            }
            if problem == .linkedDirectory && url.path == root + "/Contents/Helpers" { mode = 0o120777 }
            if url.path == executable && problem == .linkedExecutable { mode = 0o120755 }
            if url.path == executable && problem == .setID { mode |= 0o4000 }
            if problem == .writable && url.path == bundle { mode |= 0o020 }
            return .init(mode: mode, trustedOwner: problem != .foreignOwner,
                         executable: url.path != executable || problem != .nonExecutable)
        }, validate: { [self] url, role in
            events.withLock { $0.append(url.path) }
            let problem = fault.withLock { $0 }
            let host = role == .host
            guard url.path == (host ? root : bundle) else { throw Fault.missing }
            if host && problem == .unsignedHost { throw Fault.unsignedHost }
            if !host && problem == .adHocHelper { throw Fault.adHocHelper }
            if !host && problem == .invalidSignature { throw Fault.invalidSignature }
            let wrong = problem == (host ? .wrongHost : .wrongHelper)
            let id = host ? "com.dashtouch.menubar" : "com.dashtouch.helper"
            let team = host && problem == .emptyTeam ? "" : (!host && problem == .otherTeam ? "OTHER" : "TEAM")
            let main = host ? root + "/Contents/MacOS/Dashtouch" : executable
            let substituted = problem == (host ? .substitutedHost : .substitutedMain)
            return .init(identifier: wrong ? "other" : id, team: team,
                         main: URL(fileURLWithPath: substituted ? main + ".other" : main, isDirectory: false))
        })
    }

    func service(output: Data) -> HelperAutostartService {
        HelperAutostartService(trust: trust) { [self] url, operation in
            events.withLock { $0.append(url.path + " " + operation.arguments.joined(separator: " ")) }
            return (true, output)
        }
    }
}
