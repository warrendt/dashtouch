import XCTest
@testable import DashtouchCore

private let basic = #"{"connected":true,"paused":false,"sensor":"ok","fp_swap_reboot_required":false}"#

private actor Links {
    var remaining: [String?] = [nil, "http://127.0.0.1:1/", "http://127.0.0.1:65535/\n"]
    var requested: [String?] = []
    func next() -> String? { remaining.removeFirst() }
    func record(_ url: String?) { requested.append(url) }
}

@MainActor
final class StatusTests: XCTestCase {
    func testUSBPreferenceIsRoutingInformationNotPairingProof() throws {
        func decode(_ fields: String) throws -> StatusSnapshot {
            try StatusClient.decode(Data((basic.dropLast() + "," + fields + "}").utf8))
        }
        let preferred = try decode(#""preferred_board":true,"gate":true,"health":[{"id":"sensor","ok":true,"state":"ok"}]"#)
        XCTAssertTrue(preferred.usedBoardPreference)
        XCTAssertTrue(preferred.detail.contains("previously paired"))
        XCTAssertEqual(preferred.deviceReading.value, "Previously paired board")
        XCTAssertEqual(preferred.identity, .failure(.missing))
        let conflict = try decode(#""preferred_board":true,"port_problem":"multiple""#)
        XCTAssertFalse(conflict.usedBoardPreference)
        XCTAssertEqual(conflict.identity, .failure(.ambiguous))
        XCTAssertTrue(conflict.detail.contains("Identify"))
        let mismatch = try decode(#""preferred_board":true,"pairing_issue":"mismatch""#)
        XCTAssertFalse(mismatch.usedBoardPreference)
        XCTAssertEqual(mismatch.detail, PairingAdvice.message)
        XCTAssertFalse(try StatusClient.decode(Data(basic.utf8)).usedBoardPreference)
        XCTAssertThrowsError(try decode(#""preferred_board":true,"preferred_board":false"#))
    }

    func testIdentityUsesEffectiveSerialAndIndependentBodylessRead() async throws {
        let links = Links()
        let board = try XCTUnwrap(BoardAccount("Mixed-board_07.A"))
        let client = StatusClient(readLink: { nil }, transport: { request in
            await links.record(request.url?.absoluteString)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertTrue(request.allHTTPHeaderFields?.isEmpty ?? true)
            let json = basic.dropLast() + #","board_serial":"Mixed-board_07.A"}"#
            return (Data(json.utf8), 200)
        })
        let first = await client.resolve()
        let second = await client.resolve(expected: board)
        XCTAssertEqual(first, .success(board))
        XCTAssertEqual(second, first)
        let other = try XCTUnwrap(BoardAccount("mixed-board_07.A"))
        let changed = await client.resolve(expected: other)
        XCTAssertEqual(changed, .failure(.changed))
        let requests = await links.requested
        XCTAssertEqual(requests, Array(repeating: "http://127.0.0.1:3274/api/status", count: 3))
    }

    func testMissingAmbiguousAndMalformedAccountsDoNotGrantAuthority() throws {
        func identity(_ extra: String) throws -> BoardIdentity {
            try StatusClient.decode(Data((basic.dropLast() + "," + extra + "}").utf8)).identity
        }
        let board = try XCTUnwrap(BoardAccount("Board 1"))
        let key = #""board_serial":"Board 1""#
        XCTAssertEqual(try identity(key + #", "slots":{"1":{"board_serial":"Other"}}"#), .success(board))
        XCTAssertEqual(try identity(key + #", "port_problem":"multiple""#), .failure(.ambiguous))
        for extra in [key, #""board_serial":"Other""#, #""board_\u0073erial":"Other""#,
                      #""connected":false"#, #""port_problem":null,"port_problem":"two""#] {
            XCTAssertEqual(try identity(key + "," + extra), .failure(.ambiguous))
        }
        for raw in ["null", "false", "42", "[]", #"["a","b"]"#, #""""#, #"" X""#, #""X ""#,
                    #""X\nY""#, #""A\u202eB""#, "\"" + String(repeating: "a", count: 65) + "\""] {
            guard case .failure = try identity("\"board_serial\":" + raw) else { return XCTFail("Unexpected identity") }
        }
        XCTAssertEqual(try StatusClient.decode(Data(basic.utf8)).identity, .failure(.missing))
        let offline = basic.replacingOccurrences(of: "true", with: "false").dropLast() + "," + key + "}"
        XCTAssertEqual(try StatusClient.decode(Data(offline.utf8)).identity, .failure(.disconnected))
    }

    func testReadsPublishedPortEveryAttemptAndOnlyDefaultsForAbsence() async throws {
        let links = Links()
        let client = StatusClient(readLink: { await links.next() }, transport: { request in
            await links.record(request.url?.absoluteString)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertTrue(request.allHTTPHeaderFields?.isEmpty ?? true)
            XCTAssertEqual(request.timeoutInterval, 2)
            return (Data(basic.utf8), 200)
        })
        for _ in 0..<3 { _ = try await client.fetch() }
        let requests = await links.requested
        XCTAssertEqual(requests, [3274, 1, 65535].map { "http://127.0.0.1:\($0)/api/status" })
    }

    func testInvalidOrUnreadableLinkNeverReachesTransport() async {
        let invalid = ["", " ", "https://127.0.0.1:1/", "http://localhost:1/", "http://[::1]:1/",
                       "http://user@127.0.0.1:1/", "http://127.1:1/", "http://127.0.0.1/"]
            + ["0/", "65536/", "-1/", "+1/", "１/", "1", "1//", "1/?", "1/#", "1/\n\n",
               "1/\r\n", "1/ ", "1/x", "1@other/", "1/\u{0}"].map { "http://127.0.0.1:" + $0 }
        for link in invalid + [nil] {
            let client = StatusClient(readLink: {
                guard let link else { throw CocoaError(.fileReadNoPermission) }
                return link
            }, transport: { _ in
                XCTFail("Unexpected request")
                throw URLError(.badURL)
            })
            do { _ = try await client.fetch(); XCTFail("Accepted malformed link") } catch {}
        }
    }

    func testNetworkFailuresRedirectsAndInvalidBodiesFailClosed() async {
        for status in [-1, -2, 200, 204, 301, 302, 307, 401, 500] {
            let client = StatusClient(readLink: { nil }, transport: { _ in
                if status == -1 { throw URLError(.timedOut) }
                if status == -2 { throw URLError(.cannotConnectToHost) }
                return (Data((status == 200 ? "{" : basic).utf8), status)
            })
            do { _ = try await client.fetch(); XCTFail("Expected failure") } catch {}
        }
    }

    func testRedirectDelegateDeclinesNewRequestWithoutStartingTask() async throws {
        let origin = try XCTUnwrap(URL(string: "http://source.invalid/"))
        let other = try XCTUnwrap(URL(string: "http://other.invalid/"))
        let response = try XCTUnwrap(HTTPURLResponse(url: origin, statusCode: 302,
            httpVersion: nil, headerFields: ["Location": other.absoluteString]))
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: origin)
        let redirect = await StatusDelegate().urlSession(session, task: task,
            willPerformHTTPRedirection: response, newRequest: URLRequest(url: other))
        XCTAssertNil(redirect)
        XCTAssertEqual(task.state, .suspended)
    }

    func testCurrentAndOlderReadingsDiscardUnrelatedFields() throws {
        let older = try StatusClient.decode(Data(basic.utf8))
        XCTAssertEqual(older, StatusSnapshot(connected: true, portProblem: false, sensor: "ok",
            paused: false, rebootRequired: false, gate: false, denial: nil, sensorState: nil))
        for code in ["paused", "stopped", "unavailable", "secure_input_off", "unsupported_focus", "MARKER"] {
            let json = """
            {"connected":false,"port_problem":"MARKER","paused":true,"sensor":"MARKER",
             "fp_swap_reboot_required":true,"gate":true,"match_denial":"\(code)","last_match":"MARKER",
             "health":[{"id":"sensor","state":"MARKER","ok":true,"detail":"MARKER"}]}
            """
            let value = try StatusClient.decode(Data(json.utf8))
            XCTAssertEqual(value, StatusSnapshot(connected: false, portProblem: true, sensor: "unknown",
                paused: true, rebootRequired: true, gate: true,
                denial: code == "MARKER" ? "unknown" : code, sensorState: "unknown"))
            XCTAssertFalse(String(describing: value).contains("MARKER"))
        }
    }

    func testSensorRequiresExplicitConfirmation() throws {
        for (state, ok, expected) in [("ok", "true", "ok"), ("ok", "null", "unknown"),
                                     ("ok", "false", "unknown"), ("warn", "null", "warn"),
                                     ("bad", "false", "bad"), ("off", "null", "off")] {
            let extra = """
            ,"port_problem":"","match_denial":null,"health":[{"id":"device","ok":true,"state":"ok"},
            {"id":"sensor","ok":\(ok),"state":"\(state)"}]}
            """
            let value = try StatusClient.decode(Data((basic.dropLast() + extra).utf8))
            XCTAssertEqual(value.sensorState, expected)
            XCTAssertNil(value.denial)
            XCTAssertFalse(value.portProblem)
        }
    }

    func testRejectsWrongTypes() {
        for extra in [#""gate":1"#, #""match_denial":false"#, #""port_problem":[]"#,
                      #""health":[{"id":"sensor","ok":1,"state":"ok"}]"#] {
            XCTAssertThrowsError(try StatusClient.decode(Data((basic.dropLast() + "," + extra + "}").utf8)))
        }
        XCTAssertThrowsError(try StatusClient.decode(Data("{}".utf8)))
    }
}
