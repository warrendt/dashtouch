import XCTest
@testable import DashtouchCore

private func reading(_ extra: String) -> Data {
    Data("""
    {"connected":true,"paused":false,"sensor":"ok","fp_swap_reboot_required":false,\(extra)}
    """.utf8)
}

private actor Script {
    var count = 0
    func check(_ request: URLRequest) throws -> (Data, Int) {
        let paths = ["status", "token", "status", "enroll", "delete", "label", "pause", "pause"]
        let i = count
        count += 1
        guard paths.indices.contains(i) else { throw BoardProblem.unavailable }
        XCTAssertTrue(request.url?.absoluteString == "http://127.0.0.1:5555/api/" + paths[i])
        XCTAssertTrue(request.timeoutInterval == 2)
        let header = request.value(forHTTPHeaderField: "X-DT-Token")
        if i < 3 {
            XCTAssertTrue(request.httpMethod == "GET" && request.httpBody == nil && header == nil)
            return (i == 1 ? Data(#"{"token":"fixture"}"#.utf8) : reading(#""slots_used":[1]"#), 200)
        }
        XCTAssertTrue(request.httpMethod == "POST" && header == "fixture")
        XCTAssertTrue(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let expected = [#"{"slot":2,"label":""}"#, #"{"slot":1}"#, #"{"slot":2,"label":"sample"}"#,
                        #"{"paused":true}"#, #"{"paused":false}"#]
        let actual = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? NSDictionary
        let wanted = try JSONSerialization.jsonObject(with: Data(expected[i - 3].utf8)) as? NSDictionary
        XCTAssertTrue(actual != nil && actual == wanted)
        return (Data(#"{"ok":true}"#.utf8), 202)
    }
}

@MainActor
final class FingerClientTests: XCTestCase {
    func testIdentifyWireFormat() async throws {
        let id = UUID()
        let client = StatusClient(readLink: { "http://127.0.0.1:5555/" }, transport: { request in
            XCTAssertEqual(request.url?.port, 5555)
            let token = request.value(forHTTPHeaderField: "X-DT-Token")
            if request.httpMethod == "GET" {
                XCTAssertNil(token)
                if request.url?.path == "/api/token" { return (Data(#"{"token":"fixture"}"#.utf8), 200) }
                XCTAssertEqual(request.url?.path, "/api/status")
                return (reading(#""slots_used":[2],"identify":{"id":"\#(id)","state":"matched","slot":2}"#), 200)
            }
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/api/identify")
            XCTAssertEqual(token, "fixture")
            let body = try JSONDecoder().decode([String:String].self, from: request.httpBody ?? Data())
            XCTAssertEqual(body, ["action": "start", "id": id.uuidString])
            return (Data(#"{"ok":true}"#.utf8), 202)
        })
        let session = try await client.beginFingerSession(port: 5555)
        try await session.send(.identify(.start, id))
        let status = try await session.status()
        XCTAssertEqual(status.fingers?.identify, .matched(id, 2))
        XCTAssertEqual(try StatusClient.decode(reading(#""slots_used":[]"#)).fingers?.identify, .unsupported)
        XCTAssertEqual(try StatusClient.decode(reading(#""slots_used":[],"identify":null"#)).fingers?.identify, .idle)
    }

    func testIdentifyCancellationRequiresPositiveReceipt() async throws {
        let id = UUID()
        let client = StatusClient(readLink: { nil }, transport: { request in
            if request.url?.path == "/api/token" { return (Data(#"{"token":"fixture"}"#.utf8), 200) }
            XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:3274/api/identify")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-DT-Token"), "fixture")
            let body = try JSONDecoder().decode([String:String].self, from: request.httpBody ?? Data())
            XCTAssertEqual(body, ["action": "cancel", "id": id.uuidString])
            return (Data(#"{"ok":false}"#.utf8), 202)
        })
        let session = try await client.beginFingerSession(port: 3274)
        do { try await session.send(.identify(.cancel, id)); XCTFail() } catch {}
    }

    func testInventory() throws {
        let body = reading(#""slots_used":[4,1,3,1],"slots":{"1":"sample","2":"unused","3":{"label":"  "},"4":{"label":"test"}},"cap":"250","event_seq":8,"enroll_stage":"ENROLL_OK 4""#)
        let inventory = try StatusClient.decode(body).fingers
        XCTAssertTrue(inventory?.slots == [.init(id: 1, label: "sample"), .init(id: 3, label: nil), .init(id: 4, label: "test")])
        XCTAssertTrue(inventory?.freeSlot == 2 && inventory?.capacity == 200)
        XCTAssertTrue(inventory?.sequence == 8 && inventory?.stage == .enrolled(4))
        for cap in ["null", "0", "3", #""0""#, #""-1""#, #"" 2""#, #""1.1""#] {
            let value = try StatusClient.decode(reading("\"slots_used\":[],\"cap\":\(cap)")).fingers
            XCTAssertTrue(value != nil && value?.freeSlot == nil)
        }
        XCTAssertTrue(try StatusClient.decode(reading(#""slots_used":[1],"cap":"1""#)).fingers?.freeSlot == nil)
    }

    func testUnknownIndexAndAmbiguity() throws {
        for extra in [#""cap":"2""#, #""slots_used":null"#, #""slots_used":[1,201]"#, #""slots_used":[0]"#,
                      #""slots_used":["1"]"#, #""slots_used":[true]"#, #""slots_used":[1.5]"#, #""slots_used":[1.0]"#,
                      #""slots_used":[],"slots_\u0075sed":[1]"#, #""slots_used":[],"paused":true"#] {
            XCTAssertTrue(try StatusClient.decode(reading(extra)).fingers == nil)
        }
    }

    func testExactStages() {
        let cases: [(String, FingerStage)] = [("", .idle), ("ENROLL_WAIT_FINGER_1", .place),
            ("ENROLL_REMOVE_FINGER", .lift), ("ENROLL_WAIT_FINGER_2", .second), ("ENROLL_FAIL", .failed),
            ("DELETE_OK 200", .deleted(200)), ("DELETE_FAIL 2", .deleteFailed(2)),
            ("ENROLL_OK 01", .unknown), ("DELETE_OK 1 ", .unknown), ("DELETE_OK 201", .unknown)]
        for (raw, expected) in cases { XCTAssertTrue(FingerStage(raw) == expected) }
    }

    func testRejectsInvalidAuthorization() async {
        for (code, body) in [(302, #"{"token":"fixture"}"#), (403, "{}"), (200, #"{"token":""}"#),
                             (200, #"{"token":"a\nb"}"#), (200, #"{"token":"a","token":"b"}"#)] {
            let client = StatusClient(readLink: { nil }, transport: { _ in (Data(body.utf8), code) })
            do { _ = try await client.beginFingerSession(port: 3274); XCTFail() } catch {}
        }
    }

    func testPinnedOperation() async throws {
        let script = Script()
        let client = StatusClient(readLink: { "http://127.0.0.1:5555/" }, transport: { try await script.check($0) })
        let reviewed = try await client.fetch()
        XCTAssertTrue(reviewed.originPort == 5555)
        let session = try await client.beginFingerSession(port: 5555)
        let snapshot = try await session.status()
        XCTAssertTrue(snapshot == reviewed)
        for command in [FingerCommand.enrol(2), .delete(1), .label(2, "sample"), .pause(true), .pause(false)] {
            try await session.send(command)
        }
        let count = await script.count
        XCTAssertTrue(count == 8)
    }

    func testChangedOriginStopsBeforeAuth() async {
        let client = StatusClient(readLink: { nil }, transport: { _ in XCTFail(); throw BoardProblem.changed })
        do { _ = try await client.beginFingerSession(port: 5555); XCTFail() } catch {}
    }

    func testRefusals() async throws {
        for (code, body) in [(403, "{}"), (302, "{}"), (401, "{}"), (200, #"{"ok":true}"#),
                             (202, #"{"ok":1}"#), (202, #"{"ok":false}"#), (202, #"{"ok":true,"ok":false}"#)] {
            let client = StatusClient(readLink: { nil }, transport: { request in
                if request.httpMethod == "GET" { return (Data(#"{"token":"fixture"}"#.utf8), 200) }
                return (Data(body.utf8), code)
            })
            let session = try await client.beginFingerSession(port: 3274)
            do { try await session.send(.delete(1)); XCTFail() } catch {}
        }
    }
}
