import XCTest
@testable import DashtouchCore

private actor DeviceScript {
    var writes = 0
    let confirm: Bool
    init(confirm: Bool) { self.confirm = confirm }

    func respond(_ request: URLRequest) throws -> (Data, Int) {
        XCTAssertEqual(request.url?.port, 4321)
        XCTAssertEqual(request.url?.host, "127.0.0.1")
        switch request.url?.path {
        case "/api/token": return (Data(#"{"token":"fixture"}"#.utf8), 200)
        case "/api/status":
            XCTAssertNil(request.value(forHTTPHeaderField: "X-DT-Token"))
            let colour = confirm && writes > 0 ? 2 : 3
            return (Data("""
            {"connected":true,"sensor":"ok","paused":false,"fp_swap_reboot_required":false,
             "board_serial":"fixture","settings":{"idle_color":\(colour),"idle_style":1,"press_enter":true,"fp_swap":false}}
            """.utf8), 200)
        case "/api/settings":
            writes += 1
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-DT-Token"), "fixture")
            let body = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? NSDictionary
            XCTAssertEqual(body, ["key":"idle_color", "value":2])
            return (Data(#"{"ok":true}"#.utf8), 202)
        default: throw BoardProblem.unavailable
        }
    }
}

final class DeviceClientTests: XCTestCase {
    @MainActor func testInvalidOrChangedSettingCannotDispatch() async throws {
        let script = DeviceScript(confirm: true)
        let client = StatusClient(readLink: { "http://127.0.0.1:4321/" }, transport: { try await script.respond($0) })
        var before = try await client.fetch()
        for (key, value) in [(DeviceSetting.idle_style, 0), (.idle_color, 8), (.press_enter, 2), (.fp_swap, -1)] {
            do { _ = try await client.changeSetting(key, value: value, expected: before); XCTFail() } catch {}
        }
        before.boardSerial = BoardAccount("changed")
        do { _ = try await client.changeSetting(.idle_color, value: 2, expected: before); XCTFail() } catch {}
        before.originPort = 7777
        do { _ = try await client.changeSetting(.idle_color, value: 2, expected: before); XCTFail() } catch {}
        let writes = await script.writes
        XCTAssertEqual(writes, 0)
    }

    @MainActor func testScopedActivityAndExplicitUpdates() async throws {
        let client = StatusClient(readLink: { nil }, transport: { request in
            guard request.url?.host == "127.0.0.1", request.url?.port == 3274 else { throw BoardProblem.changed }
            if request.url?.path == "/api/token" { return (Data(#"{"token":"fixture"}"#.utf8), 200) }
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-DT-Token"), "fixture")
            if request.url?.path == "/api/log" {
                XCTAssertEqual(request.httpMethod, "GET")
                return (Data(#"{"events":[{"t":1,"dir":"device","text":"BOOT"}]}"#.utf8), 200)
            }
            XCTAssertEqual(request.url?.path, "/api/check-update")
            XCTAssertEqual(request.httpMethod, "POST")
            return (Data(#"{"checked":false,"error":"offline"}"#.utf8), 200)
        })
        let log = try await client.activity(port: 3274)
        XCTAssertEqual(log.map(\.text), ["BOOT"])
        let result = try await client.checkUpdate(port: 3274)
        XCTAssertFalse(result.checked)
        let invalid = StatusClient(readLink: { nil }, transport: { _ in (Data(#"{"token":"a","token":"b"}"#.utf8), 200) })
        do { _ = try await invalid.activity(port: 3274); XCTFail() } catch {}
    }

    @MainActor func testExplicitBoardTestRequiresSupportAndBothResponses() async throws {
        for passed in [true, false] {
            let client = StatusClient(readLink: { nil }, transport: { request in
                switch request.url?.path {
                case "/api/token": return (Data(#"{"token":"fixture"}"#.utf8), 200)
                case "/api/status":
                    return (Data(#"{"board_serial":"test","connected":true,"paused":false,"sensor":"ok","fp_swap_reboot_required":false,"diagnostics":true}"#.utf8), 200)
                case "/api/diagnostics":
                    XCTAssertEqual(request.httpMethod, "POST")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "X-DT-Token"), "fixture")
                    return (Data("{\"pong\":true,\"selftest\":\(passed)}".utf8), 200)
                default: throw BoardProblem.unavailable
                }
            })
            var status = try await client.fetch()
            let result = try await client.diagnose(expected: status)
            XCTAssertEqual(result, passed)
            status.device.diagnostics = false
            do { _ = try await client.diagnose(expected: status); XCTFail() } catch {}
        }
    }

    @MainActor func testSingleWriteNeedsMatchingReadback() async throws {
        for confirm in [true, false] {
            let script = DeviceScript(confirm: confirm)
            let client = StatusClient(readLink: { "http://127.0.0.1:4321/" }, transport: { try await script.respond($0) })
            let before = try await client.fetch()
            let after = try? await client.changeSetting(.idle_color, value: 2, expected: before, delay: {})
            XCTAssertEqual(after?.device.settings?.idle_color, confirm ? 2 : nil)
            let writes = await script.writes
            XCTAssertEqual(writes, 1)
        }
    }
}
