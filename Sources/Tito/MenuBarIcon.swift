import AppKit

/// The menu bar icon: the app icon's owl (5 Dec), in one colour as menu bar icons are. Drawn
/// from the same shapes as Support/AppIcon.icon (01-brow.svg, 02-rings.svg, a 1024 canvas):
/// a brow through (220, 330), (512, 420), (804, 330), and two rings centred at (356, 560) and
/// (668, 560), 150 out. While listening the rings fill in.
///
/// At menu bar size the exact shapes didn't read as the app icon (8 Dec): the 64-wide brow
/// closed its small gap above the rings, and the rings came out as heavy bands. So here the brow
/// is 48 wide and 24 higher, keeping the gap visible, and the rings' holes are 84 instead of 70,
/// closer to how the glass icon reads. 14 points tall, down from 16.
///
/// A template image, so macOS colours it for a light or dark menu bar and when it's clicked.
enum MenuBarIcon {
    static let idle = make(listening: false)
    static let listening = make(listening: true)

    private static func make(listening: Bool) -> NSImage {
        // The artwork spans x 196...828 and y 282...712 of the canvas (the brow's round ends
        // reach past the rings); 14 points tall.
        let box = NSRect(x: 196, y: 282, width: 632, height: 430)
        let height: CGFloat = 14
        let scale: CGFloat = height / box.height
        let size = NSSize(width: (box.width * scale).rounded(.up), height: height)
        let image = NSImage(size: size, flipped: true) { _ in
            let t = NSAffineTransform()
            t.scale(by: scale)
            t.translateX(by: -box.minX, yBy: -box.minY)
            t.concat()
            NSColor.black.set()

            let brow = NSBezierPath()
            brow.move(to: NSPoint(x: 220, y: 306))
            brow.line(to: NSPoint(x: 512, y: 396))
            brow.line(to: NSPoint(x: 804, y: 306))
            brow.lineWidth = 48
            brow.lineCapStyle = .round
            brow.lineJoinStyle = .round
            brow.stroke()

            for x: CGFloat in [356, 668] {
                let ring = NSBezierPath(ovalIn: NSRect(x: x - 150, y: 410, width: 300, height: 300))
                if !listening {
                    ring.append(NSBezierPath(ovalIn: NSRect(x: x - 84, y: 476, width: 168, height: 168)))
                    ring.windingRule = .evenOdd
                }
                ring.fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = listening ? "Tito, listening" : "Tito"
        return image
    }
}
