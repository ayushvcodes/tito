import AppKit
import TitoCore
import SwiftUI

/// Tito's few design tokens. Every size, space, radius and colour role in the views comes
/// from here, so the app has one type scale instead of a dozen hand-picked sizes.
enum Theme {
    /// One knob for size: fonts, spacing and window sizes all follow it. At 1, body text is
    /// 14 pt, a step above the Mac's normal 13. (1.75 was tried on 26 Nov: too big.)
    static let scale: CGFloat = 1

    // Type: four sizes, a step larger than the Mac default so a glance is enough.
    /// Labels, times, captions.
    static let small = Font.system(size: 12 * Theme.scale)
    static let smallStrong = Font.system(size: 12 * Theme.scale, weight: .semibold)
    /// Body text, the transcript, answers.
    static let body = Font.system(size: 14 * Theme.scale)
    static let bodyStrong = Font.system(size: 14 * Theme.scale, weight: .semibold)
    /// An answer's verdict or headline: the thing you glance at.
    static let headline = Font.system(size: 18 * Theme.scale, weight: .bold)
    /// Page titles in the main window.
    static let title = Font.system(size: 26 * Theme.scale, weight: .bold)
    static let mono = Font.system(size: 12 * Theme.scale, design: .monospaced)
    /// Live numbers: the meeting clock, counts. Rounded, with figures that don't jump.
    static let clock = Font.system(size: 14 * Theme.scale, weight: .semibold, design: .rounded).monospacedDigit()
    static let figure = Font.system(size: 26 * Theme.scale, weight: .bold, design: .rounded).monospacedDigit()

    // Space and shape.
    static let s1: CGFloat = 4 * scale
    static let s2: CGFloat = 8 * scale
    static let s3: CGFloat = 12 * scale
    static let s4: CGFloat = 16 * scale
    static let s5: CGFloat = 24 * scale
    /// Controls, chips, selected lines.
    static let controlRadius: CGFloat = 6 * scale
    /// Cards: round and deep, like a tvOS tile.
    static let cardRadius: CGFloat = 14 * scale

    // Motion: springs that settle quickly, and none when Reduce Motion is on.
    static func fold(_ reduceMotion: Bool) -> Animation? { reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86) }
    static func lift(_ reduceMotion: Bool) -> Animation? { reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7) }
    /// How a new answer arrives: it slides in from above and fades up.
    static var arrive: AnyTransition { AnyTransition.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity) }

    // Colour roles. One signal colour for everything you act on, like the one coloured
    // switch on a Braun radio; everything else stays grey.
    /// Blue, two tones so text and links stay readable (5 Dec): #0B5CFF in light mode (5.3:1 on
    /// white) and #2D8CFF in dark mode (5.0:1 on dark). The old #007DE3 was 4.2:1, under 4.5.
    static let signal = Color(nsColor: NSColor(name: "TitoSignal") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 45 / 255, green: 140 / 255, blue: 255 / 255, alpha: 1)    // #2D8CFF
            : NSColor(srgbRed: 11 / 255, green: 92 / 255, blue: 255 / 255, alpha: 1)     // #0B5CFF
    })
    /// The icon's colours, left to right, for wide shapes that say Tito is listening: the
    /// Start/Stop buttons and the Listening pill: an off-white capsule with near-black text, like
    /// a download button on a dark page (Ayush, 9 Dec; it was the icon's colours as a gradient
    /// from 5 Dec). A hairline edge keeps it visible on a light window. Near-black on it is 16:1.
    static let sweep = Color(red: 0xF4 / 255, green: 0xF4 / 255, blue: 0xF2 / 255)
    static let onSweep = Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255)
    static let sweepEdge = Color.black.opacity(0.12)
    /// The icon's full mesh, all six colours as on the Dock icon, as a soft glow (the welcome page).
    static var mesh: MeshGradient {
        MeshGradient(width: 3, height: 3, points: [
            [0, 0], [0.5, 0], [1, 0],
            [0, 0.5], [0.55, 0.45], [1, 0.5],
            [0, 1], [0.5, 1], [1, 1],
        ], colors: [
            Color(red: 1.0, green: 0.78, blue: 0.24), Color(red: 1.0, green: 0.54, blue: 0.24), Color(red: 1.0, green: 0.31, blue: 0.64),
            Color(red: 1.0, green: 0.54, blue: 0.24), Color(red: 1.0, green: 0.30, blue: 0.30), Color(red: 0.61, green: 0.36, blue: 1.0),
            Color(red: 0.36, green: 0.78, blue: 1.0), Color(red: 1.0, green: 0.31, blue: 0.64), Color(red: 0.61, green: 0.36, blue: 1.0),
        ])
    }
    static let warning = Color.orange
    static let chipFill = signal.opacity(0.12)
    static let cardFill = Color.primary.opacity(0.045)
    static let cardStroke = Color.primary.opacity(0.08)
    static let selection = signal.opacity(0.16)
}

extension Verdict {
    var symbol: String {
        switch self {
        case .matches: "checkmark.circle.fill"
        case .doesntMatch: "xmark.circle.fill"
        case .partly: "circle.lefthalf.filled"
        case .cantTell: "questionmark.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .matches: .green
        case .doesntMatch: .red
        case .partly: .orange
        case .cantTell: .secondary
        }
    }
}

/// A warning in one line of normal text with an orange symbol, and at most one action.
/// Orange is for the symbol only: orange text on white is about 2.2:1, too faint to read.
struct WarningRow: View {
    let text: String
    var detail: String? = nil
    var action: (label: String, run: () -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.s2) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warning)
                .accessibilityHidden(true)
            // No fixedSize(vertical:) here: when SwiftUI asks for the smallest size, a never-shrink
            // text gets squeezed to a sliver and stacks its words one per line. The silence warning
            // grew the live page to 2,107 pt that way, and the main window went blank (26 Nov,
            // found with UIProbe; reproduced offscreen).
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(Theme.body)
                if let detail {
                    Text(detail).font(Theme.small).foregroundStyle(.secondary)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if let action {
                Button(action.label, action: action.run).controlSize(.small)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Warning: \(text)")
    }
}

/// A small chip: a repo name or a PR on a transcript line.
struct Chip: View {
    let text: String
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 3) {
            Text(text)
            if let symbol { Image(systemName: symbol).imageScale(.small) }
        }
        .font(Theme.mono)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        // Neutral on purpose: colour is kept for signals (recording, verdicts, warnings).
        .background(Capsule().fill(Color.primary.opacity(0.08)))
        .overlay(Capsule().stroke(Color.primary.opacity(0.12)))
        .foregroundStyle(Color.primary.opacity(0.75))
    }
}

/// A verdict you can read from across the desk: the symbol in its colour and the words,
/// on a tint of that colour. Words always, so colour is never the only signal.
struct VerdictBadge: View {
    let verdict: Verdict

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: verdict.symbol).foregroundStyle(verdict.color)
                .symbolEffect(.bounce, options: .nonRepeating, value: verdict)
            Text(verdict.label).foregroundStyle(.primary)
        }
        .font(Theme.headline)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Capsule().fill(verdict.color.opacity(0.16)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Verdict: \(verdict.label)")
    }
}

/// The live meeting clock, the one thing that says "recording": an off-white pill (Theme.sweep)
/// with a pulsing red dot and near-black text.
struct RecordingPill: View {
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "circle.fill").font(.system(size: 7 * Theme.scale)).foregroundStyle(.red)
                .symbolEffect(.pulse, options: .repeating)
                .accessibilityHidden(true)
            Text(text).font(Theme.clock)
        }
        .foregroundStyle(Theme.onSweep)
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(Capsule().fill(Theme.sweep))
        .overlay(Capsule().strokeBorder(Theme.sweepEdge, lineWidth: 0.5))
    }
}

/// Start and Stop listening: an off-white capsule, near-black text, dimmed when disabled.
struct SweepButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.bodyStrong)
            .foregroundStyle(Theme.onSweep)
            .padding(.horizontal, Theme.s3)
            .padding(.vertical, 5)
            .background(Capsule().fill(Theme.sweep))
            .overlay(Capsule().strokeBorder(Theme.sweepEdge, lineWidth: 0.5))
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}

/// A hover highlight for plain buttons, so small controls look pressable.
struct HoverHighlight: ViewModifier {
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .padding(3)
            .background(RoundedRectangle(cornerRadius: Theme.controlRadius).fill(hover ? Color.primary.opacity(0.08) : .clear))
            .onHover { hover = $0 }
    }
}

/// The tvOS focus feel, on hover: the card lifts a little, gains a soft shadow, and settles
/// back with a spring. Still with Reduce Motion: then only the shadow changes.
struct HoverLift: ViewModifier {
    var scale: CGFloat = 1.012
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(hover && !reduceMotion ? scale : 1)
            .shadow(color: .black.opacity(hover ? 0.14 : 0.04), radius: hover ? 14 : 3, y: hover ? 6 : 1)
            .animation(Theme.lift(reduceMotion), value: hover)
            .onHover { hover = $0 }
    }
}

extension View {
    func hoverHighlight() -> some View { modifier(HoverHighlight()) }
    func hoverLift(_ scale: CGFloat = 1.012) -> some View { modifier(HoverLift(scale: scale)) }
}
