import AppKit
import XCTest
@testable import DashtouchCore

extension EvidenceTests {
    @MainActor func testIdentifyAppearances() async throws {
        typealias H = FingerHarness
        let h = H(H.identifying(.idle, label: "left index"))
        await h.open()
        var captured = false
        h.onSend = { [unowned h] command in
            switch command {
            case .identify(.start, let id):
                h.replies = [H.identifying(.waiting(id), label: "left index"),
                             H.identifying(.matched(id, 2), label: "left index")]
            case .identify(.cancel, _): h.current = H.identifying(.idle, label: "left index")
            default: XCTFail()
            }
        }
        h.onWait = { [unowned h] in
            XCTAssertEqual(h.model.phase, .waiting)
            try Offscreen.capture(FingerSheet(model: h.model), name: "fingers-identify-waiting", width: UI.fingerSheetWidth)
            captured = true
        }
        await h.run(.identify)
        await h.store.request?.value
        XCTAssertTrue(captured)
        XCTAssertEqual(h.model.matchMessage, "Matched slot 2: left index")
        let form = SettingsContent(pane: .fingers, store: h.store, version: .current,
                                   password: PasswordFixture.model(), fingers: h.model)
        try Offscreen.capture(form, name: "fingers-identify-matched", width: UI.settingsWidth,
                              height: SettingsPane.fingers.height)
    }
}
