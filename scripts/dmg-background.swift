// Draws the DMG window's background: the drag to Applications. build.sh --release runs this,
// so the picture changes with the words here. Until 0.1.0 it also explained Open Anyway,
// because releases were signed ad hoc; they're notarized now, so Tito opens with a double-click.
//
//   swift scripts/dmg-background.swift <out folder>   writes background.png and background@2x.png
//
// The window is 660 x 300 points. Finder places Tito's icon at (170, 150) and Applications at
// (490, 150), 112-point icons (build.sh sets them); the arrow and text leave room for both.
import AppKit

let width: CGFloat = 660, height: CGFloat = 300
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

let ink = NSColor(srgbRed: 0.08, green: 0.07, blue: 0.06, alpha: 1)
let blue = NSColor(srgbRed: 0.043, green: 0.36, blue: 1.0, alpha: 1)   // Tito's accent, #0B5CFF

func text(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = ink) -> NSAttributedString {
    let p = NSMutableParagraphStyle()
    p.lineSpacing = 3
    return NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                     .foregroundColor: color, .paragraphStyle: p])
}

/// Draws with y measured from the top, as the layout above is described.
func draw(_ s: NSAttributedString, x: CGFloat, top: CGFloat, width w: CGFloat) -> CGFloat {
    let r = s.boundingRect(with: NSSize(width: w, height: 400), options: [.usesLineFragmentOrigin])
    s.draw(with: NSRect(x: x, y: height - top - r.height, width: w, height: r.height), options: [.usesLineFragmentOrigin])
    return top + ceil(r.height)
}

func render(scale: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()

    // The arrow from Tito to Applications, between the two icons.
    let y = height - 150
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 262, y: y))
    arrow.line(to: NSPoint(x: 390, y: y))
    arrow.lineWidth = 3
    arrow.lineCapStyle = .round
    blue.setStroke()
    arrow.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 398, y: y))
    head.line(to: NSPoint(x: 384, y: y + 9))
    head.line(to: NSPoint(x: 384, y: y - 9))
    head.close()
    blue.setFill()
    head.fill()
    _ = draw(text("Drag Tito to Applications", size: 13, weight: .medium, color: blue), x: 250, top: 166, width: 170)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
try render(scale: 1).write(to: URL(fileURLWithPath: out + "/background.png"))
try render(scale: 2).write(to: URL(fileURLWithPath: out + "/background@2x.png"))
print("Wrote \(out)/background.png and background@2x.png")
