import SwiftUI

struct SupportView: View {
    let store: StatusStore
    @State private var help: HelpTopic?
    @State private var showingActivity = false
    @State private var checking = false
    @State private var report: UpdateReport?
    @State private var testing = false
    @State private var result: String?

    private var snapshot: StatusSnapshot? { store.failed ? nil : store.snapshot }
    private var port: Int? { snapshot?.originPort }

    var body: some View {
        Section("Checkup") {
            HStack {
                Button(store.isRefreshing ? "Checking…" : "Recheck", action: store.refresh)
                    .disabled(store.isRefreshing || store.deviceBusy)
                Spacer()
                Button("Troubleshooting…") { help = .overview }
                Button("Activity…") { showingActivity = true }
                    .disabled(port == nil || store.deviceClient == nil)
            }
            .sheet(item: $help) { HelpView(topic: $0) }
            .sheet(isPresented: $showingActivity) { ActivityView(store: store) }
            .onChange(of: port) { report = nil; result = nil }
            .onChange(of: snapshot?.device.last_update_check) { report = nil }
            .onChange(of: snapshot?.identity) { result = nil }
            if let snapshot, snapshot.usedBoardPreference {
                Label("Multiple boards detected. Using the previously paired board.", systemImage: "cable.connector")
                    .fixedSize(horizontal: false, vertical: true)
            } else if let snapshot, snapshot.portProblem {
                SectionFooter(snapshot.detail)
            }
            if let snapshot, snapshot.unpaired {
                Label(PairingAdvice.message, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            } else if let snapshot, snapshot.denial != nil {
                SectionFooter(snapshot.detail)
            }
            Button("Pair this board…") { help = .pairing }
            if let snapshot, snapshot.connected, let version = snapshot.device.fw,
               version.range(of: #"^[A-Za-z0-9._-]{1,31}$"#, options: .regularExpression) != nil {
                LabeledContent("Firmware", value: version)
            }
            if let rows = snapshot?.device.health, !rows.isEmpty {
                ForEach(rows.indices, id: \.self) { index in
                    let row = CheckupRow(rows[index])
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(row.title) · \(row.state)").fontWeight(.medium)
                            SectionFooter(row.detail)
                        }
                        Button("Help") { help = row.topic }
                            .accessibilityLabel("Help with \(row.title)")
                    }
                }
            } else {
                SectionFooter(store.invalidStatus ? HelperResponseError.guidance : store.failed ? "Helper unavailable. Check Startup in General, then recheck." : "No checkup results yet.")
            }
            if let snapshot, snapshot.device.diagnostics {
                HStack {
                    Button(testing ? "Testing…" : "Test Board") {
                        testing = true
                        result = nil
                        Task {
                            let message = await Self.testBoard(store: store, expected: snapshot)
                            if port == snapshot.originPort, self.snapshot?.identity == snapshot.identity { result = message }
                            testing = false
                        }
                    }
                    .disabled(testing || !Self.canTest(store: store, expected: snapshot))
                    SectionFooter("Checks USB communication and runs the firmware self-test. Pairing is checked separately.")
                }
                if let result { Text(result) }
            }
        }
        Section("Helper Updates") {
            let update = report ?? UpdateReport(snapshot?.device.last_update_check)
            HStack {
                Text(checking ? "Checking…" : update.title).fontWeight(.medium)
                Spacer()
                Button("Check for Updates") { checkUpdate() }
                    .disabled(checking || port == nil || store.deviceClient == nil)
            }
            if !checking {
                if let versions = update.versions { Text(versions).foregroundStyle(.secondary) }
                if let headline = update.headline { Text(verbatim: headline).lineLimit(3) }
                if let link = update.link { Link("View on GitHub", destination: link) }
            }
            SectionFooter("Check for Updates compares the helper with the upstream project on GitHub. It runs on request and never installs anything.")
        }
    }

    static func canTest(store: StatusStore, expected: StatusSnapshot) -> Bool {
        guard case .success = expected.identity else { return false }
        return !store.failed && !store.deviceBusy && store.deviceClient != nil && expected.originPort != nil
            && expected.device.diagnostics && !expected.paused && !expected.rebootRequired
    }

    static func testBoard(store: StatusStore, expected: StatusSnapshot) async -> String {
        guard canTest(store: store, expected: expected), let client = store.deviceClient else {
            return "Board unavailable. Recheck before testing."
        }
        store.deviceBusy = true
        defer { store.deviceBusy = false }
        do {
            return try await client.diagnose(expected: expected)
                ? "Board responded and passed its self-test."
                : "Board response or self-test failed. Check the connection and retry."
        } catch { return "Couldn’t complete the test. Recheck and try again." }
    }

    private func checkUpdate() {
        guard !checking, let client = store.deviceClient, let port else { return }
        checking = true
        Task {
            defer { checking = false }
            let response = try? await client.checkUpdate(port: port)
            guard self.port == port else { return }
            report = UpdateReport(response ?? DeviceUpdate(checked: false))
        }
    }
}

struct CheckupRow {
    let title: String
    let state: String
    let detail: String
    let topic: HelpTopic

    init(_ health: DeviceHealth) {
        topic = HelpTopic(fix: health.fix)
        title = ["device": "Board", "sensor": "Sensor", "password": "Password", "pairing": "Pairing",
                 "autostart": "Helper startup"][health.id] ?? "Other check"
        state = switch (health.id, health.state) {
        case ("pairing", "ok"): health.verified == true ? "Verified" : "Key found"
        case ("autostart", "ok"): "File found"
        case ("sensor", "off"): "Not checked"
        default: ["ok": "OK", "off": "Off", "warn": "Review", "bad": "Needs attention"][health.state] ?? "Unknown"
        }
        detail = switch (health.id, health.state) {
        case ("device", "ok"): "Connected"
        case ("device", "bad"): health.detail == "More than one board is plugged in" ? "More than one board connected" : "Not connected"
        case ("sensor", "ok"): "Sensor responding"
        case ("sensor", "off"): "Connect the board to check the sensor."
        case ("sensor", "warn"): "Pin orientation changed. Power-cycle the board."
        case ("sensor", "bad"): "No response. Check the wiring."
        case ("password", "ok"): "Saved in Keychain"
        case ("password", "bad"): "No saved password found"
        case ("pairing", "ok"): health.verified == true ? "A signed match verified this connection." : "Local key present. Board match not verified."
        case ("pairing", "bad"): ["Key missing", "Key unavailable"].contains(health.detail) ? "Local key unavailable" : PairingAdvice.title
        case ("pairing", "warn"): health.detail.hasPrefix("Match timed out") ? PairingAdvice.timeout : "Waiting for a verified match. Try Identify with an enrolled finger."
        case ("autostart", "ok"): "Startup file present. Check actual status in General."
        case ("autostart", "off"): "No startup file found. Check General for details."
        default: "No recognised result. Recheck or open Troubleshooting."
        }
    }
}

struct ActivityLine {
    let date: Date
    let message: String

    // Never retain raw events in view state. Even a familiar prefix can carry private data.
    static func recent(_ events: [DeviceEvent]) -> [Self] {
        events.suffix(50).reversed().compactMap { event in
            guard (0...253402300799).contains(event.t) else { return nil }
            let message: String
            switch (event.dir, event.text) {
            case ("device", "BOOT"): message = "Board started"
            case ("device", "SETTINGS_OK"): message = "Board reported settings"
            case ("device", "SET_OK"): message = "Board accepted setting"
            case ("device", "PAUSE_OK 1"): message = "Board paused"
            case ("device", "PAUSE_OK 0"): message = "Board resumed"
            case ("device", "NO_MATCH"): message = "No fingerprint match"
            case ("device", "TOUCH"): message = "Finger detected"
            case ("device", "Identify finished"): message = "Identification finished without typing"
            case ("device", "ENROLL_WAIT_FINGER_1"): message = "Waiting for the first scan"
            case ("device", "ENROLL_REMOVE_FINGER"): message = "Waiting for finger lift"
            case ("device", "ENROLL_WAIT_FINGER_2"): message = "Waiting for the second scan"
            case ("device", "ENROLL_FAIL"): message = "Enrolment failed"
            case ("device", "ERR typing_stopped"): message = "Typing stopped"
            case ("device", "ERR helper_timeout"): message = "Board timed out waiting for the helper"
            case ("device", "ERR sensor_unreachable"): message = "Board could not reach the sensor"
            case ("host", "INDEX"): message = "Helper requested enrolled slots"
            case ("device", "TYPED"): message = "Board finished typing"
            case ("device", "PONG"): message = "Board responded"
            case ("device", "SELFTEST_OK"): message = "Board self-test passed"
            case ("device", "SELFTEST_FAIL"): message = "Board self-test failed"
            case ("host", "STATUS"): message = "Helper requested status"
            case ("host", "SETTINGS"): message = "Helper requested settings"
            case ("helper", "Pairing check failed"): message = "Helper rejected pairing"
            case ("helper", "Typing blocked: unsupported_focus"): message = "Typing blocked: unsupported window"
            case ("helper", "Typing blocked: credentials"): message = "Keychain unavailable"
            case ("helper", "Typing blocked: timeout"): message = "Response deadline missed"
            case ("helper", "port lost; waiting for the board to come back..."): message = "Helper lost connection"
            case ("web", "pause: set to True"): message = "Pause requested"
            case ("web", "pause: set to False"): message = "Resume requested"
            default: return nil
            }
            return Self(date: Date(timeIntervalSince1970: event.t), message: message)
        }
    }

    @MainActor static func poll(fetch: () async throws -> [DeviceEvent], publish: ([Self]?) -> Void) async {
        while !Task.isCancelled {
            let lines = try? await recent(fetch())
            guard !Task.isCancelled else { return }
            publish(lines)
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }
}

private struct ActivityView: View {
    let store: StatusStore
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [ActivityLine] = []
    @State private var failed = false

    var body: some View {
        let port = store.failed ? nil : store.snapshot?.originPort
        VStack(alignment: .leading, spacing: 12) {
            Text("Activity").font(.title2.bold())
            SectionFooter("Recent recognised events only, newest first. Closing this window stops activity checks.")
            List {
                if failed { Text("Activity unavailable. Check the helper.") }
                else if lines.isEmpty { Text("No recent events to show.") }
                ForEach(lines.indices, id: \.self) { index in
                    HStack {
                        Text(lines[index].date, style: .time).monospacedDigit().foregroundStyle(.secondary)
                        Text(lines[index].message)
                    }
                }
            }
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20).frame(width: 450, height: 380)
        .task(id: port) {
            lines = []
            guard let client = store.deviceClient, let port else { failed = true; return }
            await ActivityLine.poll(fetch: { try await client.activity(port: port) }) { events in
                failed = events == nil
                lines = events ?? []
            }
        }
    }
}

struct UpdateReport {
    let title: String
    var versions: String?
    var link: URL?
    var headline: String?

    init(_ update: DeviceUpdate?) {
        guard let update else { title = "Not checked yet"; return }
        guard update.checked else {
            title = update.error == "Couldn't reach GitHub just now." ? "Couldn’t reach GitHub" : "Update check failed"
            return
        }
        guard let current = update.current, let latest = update.latest,
              let installed = Self.version(current), let published = Self.version(latest),
              let available = update.update_available, available == installed.lexicographicallyPrecedes(published),
              let security = update.security, update.error == nil else {
            title = "Invalid update response"
            return
        }
        versions = "Current: \(current) · Latest: \(latest)"
        guard available else { title = "Helper is up to date"; return }
        title = security ? "Security update available" : "Update available"
        if let text = update.headline, (1...180).contains(text.utf8.count),
           !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) { headline = text }
        let project = "https://github.com/anildash/dashtouch"
        if let url = update.url, [project, project + "/releases", project + "/releases/latest",
                                  project + "/releases/tag/v" + latest].contains(url) { link = URL(string: url) }
    }

    private static func version(_ text: String) -> [Int]? {
        guard (1...32).contains(text.utf8.count), text.utf8.allSatisfy({ $0 == 46 || (48...57).contains($0) }) else { return nil }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Int($0) }
        return numbers.count == parts.count ? numbers : nil
    }
}
