// Render with `swift macos/tools/Icon.swift <output-directory>`, then use
// iconutil -c icns <output-directory>/AppIcon.iconset -o macos/AppIcon.icns
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let set = root.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)

func ink(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func render(_ size: Int, inset: Int = 0, background: NSColor? = nil) -> Data {
    let width = size + 2 * inset
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: width,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    let cg = context.cgContext
    let full = CGRect(x: 0, y: 0, width: width, height: width)
    cg.clear(full)
    if let background { cg.setFillColor(background.cgColor); cg.fill(full) }
    cg.translateBy(x: CGFloat(inset), y: CGFloat(size + inset))
    let scale = CGFloat(size) / 1024
    cg.scaleBy(x: scale, y: -scale)
    func shade(_ path: NSBezierPath, _ colours: [Int]) {
        NSGradient(colors: colours.map { ink($0) })!.draw(in: path, angle: 68)
    }
    func disk(_ r: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: CGRect(x: 512-r, y: 512-r, width: 2*r, height: 2*r))
    }
    func glow(_ path: NSBezierPath, _ rgb: Int, _ blur: CGFloat, _ offset: CGFloat = 0) {
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -offset * scale), blur: blur * scale, color: ink(rgb, 0.78).cgColor)
        ink(rgb).setFill(); path.fill()
        cg.restoreGState()
    }
    let tile = NSBezierPath()
    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }
    tile.move(to: point(398, 100))
    tile.line(to: point(626, 100))
    tile.curve(to: point(924, 398), controlPoint1: point(850, 100), controlPoint2: point(924, 174))
    tile.line(to: point(924, 626))
    tile.curve(to: point(626, 924), controlPoint1: point(924, 850), controlPoint2: point(850, 924))
    tile.line(to: point(398, 924))
    tile.curve(to: point(100, 626), controlPoint1: point(174, 924), controlPoint2: point(100, 850))
    tile.line(to: point(100, 398))
    tile.curve(to: point(398, 100), controlPoint1: point(100, 174), controlPoint2: point(174, 100))
    tile.close()
    glow(tile, 0x080919, 23, 15)
    shade(tile, [0x515572, 0x282B47, 0x171B33, 0x090C1A])
    tile.lineWidth = 4; ink(0xE7E9FF, 0.20).setStroke(); tile.stroke()
    let small = size <= 32
    shade(disk(358), [0x111128, 0x494B70, 0x62618D])
    shade(disk(350), [0x070817, 0x1C1236])
    glow(disk(326), 0x9729FF, 45)
    shade(disk(326), [0x8B67FF, 0xCF4BFF, 0xA228FF, 0x6164FF])
    shade(disk(316), [0xDCD4FF, 0xF3A8FF, 0xB474FF])
    glow(disk(small ? 265 : 297), 0xAC46FF, 22)
    shade(disk(small ? 259 : 285), [0x332F60, 0x1F1841, 0x100F28])
    if !small {
        let edge = disk(279)
        edge.lineWidth = 3; ink(0x7660B9, 0.45).setStroke(); edge.stroke()
    }
    cg.translateBy(x: 512, y: 512)
    cg.rotate(by: 0.16)
    cg.translateBy(x: -512, y: -512)
    // Each row is a continuous ridge: start, then groups of two controls and an endpoint.
    let ridges: [[CGFloat]] = small ? [
        [331,515, 331,253, 700,248, 695,515],
        [366,621, 437,563, 361,406, 512,406, 653,406, 580,554, 659,607],
        [447,677, 510,614, 512,564, 512,500],
        [563,666, 577,648, 582,636, 587,620]
    ] : [
        [378,321, 455,254, 572,253, 646,321],
        [301,498, 301,318, 566,267, 683,394],
        [708,433, 737,491, 704,524, 745,557],
        [302,570, 365,525, 317,456, 403,399, 513,326, 667,386, 669,502, 669,555, 681,586, 710,608],
        [333,618, 389,579, 387,540, 394,499],
        [410,458, 473,379, 615,405, 619,509, 620,571, 644,626, 673,651],
        [377,659, 449,588, 430,538, 454,493, 477,449, 566,454, 568,516, 571,583, 594,649, 629,689],
        [431,693, 487,628, 507,569, 512,515],
        [484,719, 507,690, 523,667, 535,634, 547,668, 559,692, 577,711]
    ]
    for row in ridges {
        let line = NSBezierPath()
        line.move(to: point(row[0], row[1]))
        for i in stride(from: 2, to: row.count, by: 6) {
            line.curve(to: point(row[i+4], row[i+5]), controlPoint1: point(row[i], row[i+1]),
                       controlPoint2: point(row[i+2], row[i+3]))
        }
        line.lineCapStyle = .round; line.lineJoinStyle = .round
        line.lineWidth = small ? 49 : (size <= 64 ? 32 : 26)
        ink(0xF5F2FF).setStroke(); line.stroke()
    }
    return bitmap.representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    for factor in 1...2 {
        let name = "icon_\(points)x\(points)" + (factor == 2 ? "@2x" : "") + ".png"
        try render(points * factor).write(to: set.appendingPathComponent(name))
    }
}
for (name, size) in [("finder", 32), ("dock", 128)] {
    for (scheme, colour) in [("light", 0xF4F4F6), ("dark", 0x232328)] {
        try render(size, inset: 12, background: ink(colour))
            .write(to: root.appendingPathComponent("icon-\(name)-\(scheme).png"))
    }
}
