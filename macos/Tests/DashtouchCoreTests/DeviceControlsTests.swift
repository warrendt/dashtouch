import XCTest
@testable import DashtouchCore

private actor SettingsBoard {
    var values = DeviceSettings(idle_color: 3, idle_style: 1, press_enter: true, fp_swap: false)
    var writes = 0
    var restart = false
    enum Response { case accept, reject, noReadback }
    let response: Response

    init(_ response: Response = .accept) { self.response = response }

    func reply(_ request: URLRequest) throws -> (Data, Int) {
        switch request.url?.path {
        case "/api/token": return (Data(#"{"token":"fixture"}"#.utf8), 200)
        case "/api/status":
            return (Data("""
            {"connected":true,"sensor":"ok","paused":false,"board_serial":"test",
             "fp_swap_reboot_required":\(restart),"settings":{"idle_color":\(values.idle_color),
             "idle_style":\(values.idle_style),"press_enter":\(values.press_enter),"fp_swap":\(values.fp_swap == true)}}
            """.utf8), 200)
        case "/api/settings":
            writes += 1
            if response == .reject { return (Data(), 409) }
            if response == .noReadback { return (Data(#"{"ok":true}"#.utf8), 202) }
            let body = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
            let key = try XCTUnwrap(body?["key"] as? String)
            let n = try XCTUnwrap(body?["value"] as? Int)
            restart = key == "fp_swap"
            values = DeviceSettings(idle_color: key == "idle_color" ? n : values.idle_color,
                                    idle_style: key == "idle_style" ? n : values.idle_style,
                                    press_enter: key == "press_enter" ? n == 1 : values.press_enter,
                                    fp_swap: restart ? n == 1 : values.fp_swap)
            return (Data(#"{"ok":true}"#.utf8), 202)
        default: throw BoardProblem.unavailable
        }
    }
}

@MainActor final class DeviceControlsTests: XCTestCase {
    private func store(_ board: SettingsBoard) async throws -> StatusStore {
        let client = StatusClient(readLink: { "http://127.0.0.1:4321/" }, transport: { try await board.reply($0) })
        let store = StatusStore(deviceClient: client, fetch: { throw BoardProblem.unavailable })
        store.accept(try await client.fetch())
        return store
    }

    func testPaletteAndWarnings() async {
        XCTAssertEqual(RingColour.allCases.map(\.name), ["Off", "Red", "Blue", "Purple", "Green", "Yellow", "Cyan", "White"])
        XCTAssertEqual(RingColour.allCases.filter { $0.warning != nil }.map(\.rawValue), [1, 4, 5, 6, 7])
        XCTAssertNil(RingColour(rawValue: 8))
    }

    func testPreviewCancelAndReadback() async throws {
        let board = SettingsBoard()
        let store = try await store(board)
        let model = DeviceModel()
        model.preview(.idle_color, 5, store)
        XCTAssertEqual(model.pending?.value, 5)
        model.cancel()
        await model.confirm(store)
        let count = await board.writes
        XCTAssertEqual(count, 0)
        for key in DeviceSetting.allCases {
            for value in key.range where store.snapshot?.device.settings?[key] != value {
                model.preview(key, value, store)
                await model.confirm(store)
                XCTAssertEqual(store.snapshot?.device.settings?[key], value)
                XCTAssertFalse(store.deviceBusy)
            }
        }
        XCTAssertEqual(store.snapshot?.rebootRequired, true)
    }

    func testConflictStaleAndUnsupported() async throws {
        let board = SettingsBoard()
        let store = try await store(board)
        let model = DeviceModel()
        var snapshot = try XCTUnwrap(store.snapshot)
        model.preview(.idle_color, 8, store)
        XCTAssertNil(model.pending)
        model.preview(.idle_color, 4, store)
        store.deviceBusy = true
        await model.confirm(store)
        XCTAssertTrue(store.deviceBusy)
        store.deviceBusy = false
        model.preview(.press_enter, 0, store)
        store.refresh()
        await store.request?.value
        await model.confirm(store)
        XCTAssertNotNil(model.message)
        snapshot.device.settings = DeviceSettings(idle_color: 0, idle_style: 1, press_enter: true, fp_swap: nil)
        store.accept(snapshot)
        model.preview(.fp_swap, 1, store)
        XCTAssertNil(model.pending)
        model.preview(.idle_style, 2, store)
        XCTAssertNil(model.pending)
        let offline = try StatusClient.decode(Data(#"{"connected":false,"sensor":"unknown","paused":false,"fp_swap_reboot_required":false}"#.utf8))
        store.accept(offline)
        XCTAssertNotNil(model.blocker(store))
        let count = await board.writes
        XCTAssertEqual(count, 0)
    }

    func testRejectedAndTimedOutChangesKeepReading() async throws {
        for response in [SettingsBoard.Response.reject, .noReadback] {
            let store = try await store(SettingsBoard(response))
            let model = DeviceModel()
            model.preview(.press_enter, 0, store)
            await model.confirm(store)
            XCTAssertTrue(model.message?.contains("Refresh") == true)
            XCTAssertFalse(store.deviceBusy)
            XCTAssertEqual(store.snapshot?.device.settings?.press_enter, true)
        }
    }

    func testRingSignalsAndStaleReading() async throws {
        let store = try await store(SettingsBoard())
        var snapshot = try XCTUnwrap(store.snapshot)
        XCTAssertEqual(RingReading.current(snapshot, failed: false).colour, .purple)
        for (line, colour) in [("TOUCH", RingColour.white), ("TYPED", .green), ("NO_MATCH", .red), ("ERR helper_timeout", .yellow)] {
            snapshot.device.last_line = line
            XCTAssertEqual(RingReading.current(snapshot, failed: false).colour, colour)
        }
        XCTAssertNil(RingReading.current(snapshot, failed: true).colour)
    }
}
