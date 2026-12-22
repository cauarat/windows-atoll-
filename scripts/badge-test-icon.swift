// Draws a "TESTE" badge on a test build's icon, so the Notchy you are trying
// out can be told from a released one, and one test build from the next.
//
//   swift badge-test-icon.swift <in.icns> <out.icns> <label> <colour-seed>
//
// The band carries the label (when it was built) and its colour is picked from
// the seed, so two builds in a row do not look the same. Run by
// scripts/install-mac.sh on Debug builds only; a release keeps the plain icon.
import AppKit

let args = CommandLine.arguments
guard args.count >= 5, let source = NSImage(contentsOfFile: args[1]) else {
    FileHandle.standardError.write("usage: badge-test-icon.swift in.icns out.icns label seed\n".data(using: .utf8)!)
    exit(1)
}
let output = args[2]
let label = args[3]
let seed = args[4].unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }

// Bright, far apart, and none of them the icon's own orange.
let palette: [NSColor] = [
    NSColor(srgbRed: 0.16, green: 0.47, blue: 0.98, alpha: 1), // blue
    NSColor(srgbRed: 0.55, green: 0.27, blue: 0.95, alpha: 1), // purple
    NSColor(srgbRed: 0.10, green: 0.68, blue: 0.42, alpha: 1), // green
    NSColor(srgbRed: 0.90, green: 0.20, blue: 0.45, alpha: 1), // pink
    NSColor(srgbRed: 0.05, green: 0.62, blue: 0.72, alpha: 1), // teal
    NSColor(srgbRed: 0.20, green: 0.22, blue: 0.28, alpha: 1), // graphite
]
let colour = palette[Int(seed % UInt32(palette.count))]

func render(_ px: Int) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    source.draw(in: NSRect(x: 0, y: 0, width: s, height: s))

    // A pill across the orange top of the icon, clear of Mochi's face
    // (Apple's template leaves about 10% clear round the edge).
    let h = s * (px >= 64 ? 0.22 : 0.2)
    let band = NSRect(x: s * 0.15, y: s * 0.86 - h, width: s * 0.70, height: h)
    let pill = NSBezierPath(roundedRect: band, xRadius: band.height / 2, yRadius: band.height / 2)
    colour.setFill()
    pill.fill()
    NSColor.white.withAlphaComponent(0.9).setStroke()
    pill.lineWidth = max(1, s * 0.012)
    pill.stroke()

    // Too small to read below 64 px: the colour alone says it there.
    if px >= 64 {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        func line(_ text: String, size: CGFloat, weight: NSFont.Weight, y: CGFloat) {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size, weight: weight),
                .foregroundColor: NSColor.white,
                .paragraphStyle: style,
            ]
            let h = size * 1.25
            NSAttributedString(string: text, attributes: attrs)
                .draw(in: NSRect(x: band.minX, y: y - h / 2, width: band.width, height: h))
        }
        line("TESTE", size: band.height * 0.42, weight: .heavy, y: band.midY + band.height * 0.17)
        line(label, size: band.height * 0.3, weight: .semibold, y: band.midY - band.height * 0.24)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let fm = FileManager.default
let set = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("notchy-badge-\(getpid()).iconset")
try? fm.removeItem(at: set)
try fm.createDirectory(at: set, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: set) }

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        guard let png = render(base * scale) else { exit(1) }
        try png.write(to: set.appendingPathComponent(name))
    }
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", set.path, "-o", output]
try iconutil.run()
iconutil.waitUntilExit()
exit(iconutil.terminationStatus)
