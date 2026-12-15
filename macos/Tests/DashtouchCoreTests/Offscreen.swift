import AppKit
import SwiftUI
import XCTest

/// Render real view content, without opening a menu, ordering a window on screen
/// or changing the appearance of this session or any other application.
@MainActor enum Offscreen {
    static func capture<V: View>(_ view: V, name: String, width: CGFloat,
                                 height: CGFloat? = nil) throws {
        _ = NSApplication.shared
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["DASHTOUCH_EVIDENCE"])
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        for scheme in [ColorScheme.light, .dark] {
            let appearance = try XCTUnwrap(NSAppearance(named: scheme == .dark ? .darkAqua : .aqua))
            let content = view.frame(width: width, height: height)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, scheme)
            let host = NSHostingView(rootView: content)
            let frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = appearance
            window.contentView = host
            defer { window.contentView = nil }
            host.layoutSubtreeIfNeeded()
            XCTAssertFalse(window.isVisible)
            XCTAssertEqual(host.bounds.width, width, accuracy: 1)
            // A checking card is just two lines; compare to its actual fitting size.
            XCTAssertGreaterThanOrEqual(host.bounds.height, 44)
            XCTAssertEqual(host.bounds.height, host.fittingSize.height, accuracy: 1)
            if let height { XCTAssertEqual(host.bounds.height, height, accuracy: 1) }
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            let decoded = try XCTUnwrap(NSBitmapImageRep(data: png))
            XCTAssertEqual(decoded.pixelsWide, rep.pixelsWide)
            XCTAssertEqual(decoded.pixelsHigh, rep.pixelsHigh)
            // A uniform background or transparent frame isn't useful evidence.
            var values = Set<Int>()
            for y in stride(from: 0, to: decoded.pixelsHigh, by: 3) {
                for x in stride(from: 0, to: decoded.pixelsWide, by: 3) {
                    if let c = decoded.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 {
                        values.insert(Int((c.redComponent + c.greenComponent + c.blueComponent) * 85))
                    }
                }
            }
            XCTAssertGreaterThan(values.count, 10, "Empty render: \(name)")
            let file = "\(name)-\(scheme == .dark ? "dark" : "light").png"
            try png.write(to: directory.appendingPathComponent(file), options: .atomic)
            print("Rendered \(file) \(rep.pixelsWide)x\(rep.pixelsHigh)")
        }
    }
}
