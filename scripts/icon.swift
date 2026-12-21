import AppKit
import SwiftUI

// Tito's app icon: a pitch's centre circle with the halfway line drawn as a voice waveform.
// Drawn on Apple's macOS grid: a 1024 canvas, an 824 body with a continuous-corner radius.

struct TitoIcon: View {
    let blue = Color(red: 0 / 255, green: 125 / 255, blue: 227 / 255)  // #007DE3

    var body: some View {
        ZStack {
            Color.clear
            body824
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.28), radius: 18, y: 12)
        }
        .frame(width: 1024, height: 1024)
    }

    private var body824: some View {
        let shape = RoundedRectangle(cornerRadius: 186, style: .continuous)
        return ZStack {
            // Ground: the signal blue, lighter at the top like light falling on a pitch.
            shape.fill(LinearGradient(colors: [Color(red: 0.16, green: 0.62, blue: 1.0), blue, Color(red: 0.0, green: 0.33, blue: 0.70)],
                                      startPoint: .top, endPoint: .bottom))
            // Mowing stripes, tone on tone.
            HStack(spacing: 0) {
                ForEach(0..<8) { i in Rectangle().fill(Color.white.opacity(i.isMultiple(of: 2) ? 0.035 : 0)) }
            }
            .clipShape(shape)
            mark
            // Glass: a soft sheen across the top, and a hairline edge.
            shape.fill(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.0)], startPoint: .top, endPoint: .center))
                .blendMode(.screen)
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 3)
        }
    }

    /// The centre circle, the halfway line running to the touchlines, and inside the circle the
    /// line becomes a voice: a waveform, tallest at the centre spot.
    private var mark: some View {
        let heights: [CGFloat] = [26, 52, 96, 156, 230, 156, 96, 52, 26]
        let ring: CGFloat = 452, stroke: CGFloat = 26
        return ZStack {
            // The halfway line, from each touchline to the ring.
            HStack(spacing: 0) {
                Rectangle().fill(Color.white.opacity(0.92)).frame(width: (824 - ring) / 2 + stroke / 2, height: 10)
                Spacer(minLength: 0)
                Rectangle().fill(Color.white.opacity(0.92)).frame(width: (824 - ring) / 2 + stroke / 2, height: 10)
            }
            .frame(width: 824)
            Circle()
                .stroke(Color.white, lineWidth: stroke)
                .frame(width: ring, height: ring)
            HStack(spacing: 18) {
                ForEach(Array(heights.enumerated()), id: \.offset) { _, h in
                    Capsule().fill(Color.white).frame(width: 24, height: h)
                }
            }
        }
        .shadow(color: Color(red: 0, green: 0.15, blue: 0.4).opacity(0.35), radius: 12, y: 8)
    }
}

@MainActor
func render(_ size: CGFloat, to path: String) {
    let renderer = ImageRenderer(content: TitoIcon().scaleEffect(size / 1024).frame(width: size, height: size))
    renderer.scale = 1
    guard let cg = renderer.cgImage else { fatalError("no image") }
    let rep = NSBitmapImageRep(cgImage: cg)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let out = CommandLine.arguments[1]
MainActor.assumeIsolated {
    for (name, px) in [("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
                       ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
                       ("icon_512x512", 512), ("icon_512x512@2x", 1024)] {
        render(CGFloat(px), to: "\(out)/\(name).png")
    }
}
