import SwiftUI

enum HelpTopic: String, CaseIterable, Identifiable {
    case overview, yellow, disconnected = "not-connected", sensor = "no-purple"
    case rotate, pairing, autostart, updates

    var id: String { rawValue }

    init(fix: String) {
        let anchor = fix.hasPrefix("#") ? String(fix.dropFirst()) : fix
        let name = anchor.hasPrefix("help-") ? String(anchor.dropFirst(5)) : anchor
        self = Self(rawValue: name) ?? .overview
    }

    var title: String {
        switch self {
        case .overview: "Troubleshooting"
        case .yellow: "Yellow after a touch"
        case .disconnected: "Board not connected"
        case .sensor: "No purple light or sensor response"
        case .rotate: "Change a password or pairing key"
        case .pairing: "Pair this board"
        case .autostart: "Start the helper at login"
        case .updates: "How update checks work"
        }
    }

    var guidance: String {
        switch self {
        case .overview:
            "Choose a symptom below. After making a change, close this guide and click Recheck in Advanced."
        case .yellow:
            "If yellow isn’t your idle colour, the board may have recognised a finger without getting a usable reply. In General, check that the helper is running. Review Password and Pairing in Checkup. The warning clears after a successful touch."
        case .disconnected:
            "If several ESP32-S3 boards are connected, leave only the paired board connected and use Fingers → Identify with an enrolled finger. After a verified match, the helper can remember that board when you reconnect the others.\n\nIf no board appears, reseat both ends and try a data cable directly on your Mac. A charge-only cable can power the ring without connecting the board."
        case .sensor:
            "Check the idle colour in Device first. If the sensor isn’t answering, unplug the board and check all six wires, especially the white touch power wire. Verify the data wire orientation. After changing pin orientation, disconnect power and reconnect before rechecking."
        case .rotate:
            "If a password was exposed, change it immediately in macOS System Settings. Then update the saved copy in Dashtouch → Password. This doesn’t change fingerprints or pairing.\n\nPairing key rotation is separate. Use the project’s pairing setup only when ready to reflash the intended board with the new key. Changing just the Mac’s key stops pairing."
        case .pairing:
            "To keep your current pairing, plug in the board already paired with this Mac. Enrolling a finger doesn’t pair a board.\n\nTo replace the pairing, connect only the intended board to the Mac that will use it. The pairing key is built into the firmware. This app can’t change it over USB.\n\n1. Prepare the Dashtouch checkout, its virtual environment and Arduino CLI with the ESP32 core.\n2. From that checkout run .venv/bin/dashtouch pairing and confirm the reflash. This replaces this Mac’s key before building. The previous board will stop working here.\n3. After upload, reset the board, then use Fingers → Identify with an enrolled finger to verify pairing."
        case .autostart:
            "In General → Startup, click Check Status. Check the helper now and at next login separately. Enable helper startup there if needed. Opening the menu app at login is a separate setting."
        case .updates:
            "Check for Updates asks the helper to fetch the project’s version file from GitHub and compare versions locally. GitHub sees the network request, not your password or fingerprints. Review security updates promptly. Nothing installs automatically."
        }
    }
}

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var topic: HelpTopic

    init(topic: HelpTopic) { _topic = State(initialValue: topic) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Troubleshooting").font(.title2.bold())
            Picker("Topic", selection: $topic) {
                ForEach(HelpTopic.allCases) { Text($0.title).tag($0) }
            }
            Text(topic.guidance).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 450)
    }
}
