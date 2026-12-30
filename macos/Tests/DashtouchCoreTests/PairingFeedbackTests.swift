import AppKit
import XCTest
@testable import DashtouchCore

private func mismatch(_ id: UUID? = nil, legacy: Bool = false) throws -> StatusSnapshot {
    let state = legacy ? "waiting" : "unpaired"
    let session = id.map { "{\"id\":\"\($0.uuidString)\",\"state\":\"\(state)\"}" } ?? "null"
    let issue = legacy ? "" : "\"pairing_issue\":\"mismatch\","
    let response = """
    {"connected":true,"sensor":"ok","paused":false,"gate":true,"fp_swap_reboot_required":false,
     "board_serial":"Demo-Board","hmac_failures":1,\(issue)"identify":\(session),"fw":"0.1.0",
     "event_seq":11,"slots_used":[2],"cap":"200","slots":{"2":"Left index"},"enroll_stage":"",
     "health":[{"id":"device","label":"Device","ok":true,"state":"ok","detail":"Connected","fix":"help-not-connected"},
               {"id":"sensor","label":"Sensor","ok":true,"state":"ok","detail":"Responding","fix":"help-no-purple"},
               {"id":"pairing","label":"Pairing","ok":false,"state":"bad","detail":"Rejected signature","fix":"help-pairing"}]}
    """
    var reading = try StatusClient.decode(Data(response.utf8))
    reading.originPort = 45678
    return reading
}

@MainActor final class PairingFeedbackTests: XCTestCase {
    func testMismatchEndsOwnIdentifyImmediatelyEvenWithOlderHelper() async throws {
        for legacy in [true, false] {
            let h = FingerHarness(FingerHarness.identifying(.idle))
            await h.open()
            h.onSend = { [unowned h] command in
                if case .identify(.start, let id) = command { h.current = try mismatch(id, legacy: legacy) }
            }
            h.onWait = { XCTFail("Must not wait out the identification window") }
            await h.run(.identify)
            XCTAssertEqual(h.model.phase, .result(.unpaired))
            guard case .identify(.start, let id) = h.sent.first else { return XCTFail() }
            XCTAssertEqual(h.sent, [.identify(.start, id), .identify(.cancel, id)])
            XCTAssertNil(h.model.matchedSlot)
            XCTAssertEqual(h.store.reading.state, .attention)
            XCTAssertTrue(h.store.reading.subtitle.contains("This board isn't paired with this Mac"))
            XCTAssertEqual(CheckupRow(try XCTUnwrap(h.current.device.health.last)).detail, PairingAdvice.title)
        }
    }

    func testOtherFailuresAreNotMismatches() async throws {
        for (code, result) in [("timeout", FingerResult.responseTimeout), ("credentials", .credentials)] {
            let h = FingerHarness(FingerHarness.identifying(.idle))
            await h.open()
            h.onSend = { [unowned h] command in
                if case .identify(.start, let id) = command {
                    h.current = FingerHarness.identifying(code == "timeout" ? .timeout(id) : .credentials(id))
                }
            }
            await h.run(.identify)
            XCTAssertEqual(h.model.phase, .result(result))
        }
        let supported = Fixtures.snapshot(denial: "unsupported_focus")
        XCTAssertFalse(supported.unpaired)
        XCTAssertEqual(supported.detail, PairingAdvice.focus)
        XCTAssertTrue(Fixtures.card(supported).subtitle.contains("locked Passwords"))
    }

    func testNonJSONAndHTTPFailuresHideOldPairingUntilRecovery() async throws {
        for (body, status) in [("<html>private</html>", 200), ("", 200), ("{", 200), ("{}", 403), ("error", 500)] {
            let client = StatusClient(readLink: { nil }, transport: { _ in (Data(body.utf8), status) })
            let store = StatusStore(fetch: { try await client.fetch() })
            store.accept(try mismatch())
            store.refresh(); await store.request?.value
            XCTAssertTrue(store.failed && store.invalidStatus)
            XCTAssertEqual(store.reading.subtitle, HelperResponseError.guidance)
            XCTAssertFalse(store.reading.safeDetail.contains("private"))
            store.accept(Fixtures.snapshot())
            XCTAssertFalse(store.failed || store.invalidStatus)
        }
    }
}

extension EvidenceTests {
    @MainActor func testPairingFeedbackAppearances() async throws {
        let h = FingerHarness(FingerHarness.identifying(.idle))
        await h.open()
        h.onSend = { [unowned h] command in
            if case .identify(.start, let id) = command { h.current = try mismatch(id) }
            if case .identify(.cancel, _) = command { h.current = try mismatch() }
        }
        await h.run(.identify)
        await h.store.request?.value
        XCTAssertEqual(h.model.phase, .result(.unpaired))
        try Offscreen.capture(FingerSheet(model: h.model), name: "unpaired-identify", width: UI.fingerSheetWidth)
        h.model.dismiss()
        for (pane, name) in [(SettingsPane.advanced, "checkup"), (.fingers, "fingers")] {
            let view = SettingsContent(pane: pane, store: h.store, version: .current,
                                       password: PasswordFixture.model(), fingers: h.model)
            try Offscreen.capture(view, name: "unpaired-\(name)", width: UI.settingsWidth, height: pane.height)
        }
        let failed = StatusStore(fetch: { throw HelperResponseError.invalidStatus })
        failed.refresh(); await failed.request?.value
        for (name, card) in [("unpaired", h.store.reading), ("invalid-response", failed.reading),
                             ("unsupported-focus", Fixtures.card(Fixtures.snapshot(denial: "unsupported_focus")))] {
            try Offscreen.capture(StatusCard(reading: card, copy: { _ in XCTFail() }),
                                  name: "status-\(name)", width: UI.cardWidth)
        }
    }
}
