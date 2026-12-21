import TitoCore
import SwiftUI

/// The two meters for a running session. Watches only the live numbers, so it redraws
/// 10 times a second without redrawing the window around it.
struct LiveLevelBar: View {
    @ObservedObject var live: LiveNumbers
    let active: Bool

    var body: some View { LevelBar(me: live.me, others: live.others, active: active) }
}

/// Two small meters, one per stream, so you can see whether each one hears anything.
struct LevelBar: View {
    let me: Double
    let others: Double
    let active: Bool

    var body: some View {
        HStack(spacing: 14) {
            Meter(label: "Room", dbfs: me, active: active)
            Meter(label: "Call", dbfs: others, active: active)
        }
        .padding(.horizontal, Theme.s3)
        .padding(.bottom, Theme.s2)
    }
}

struct Meter: View {
    let label: String
    let dbfs: Double
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 0 at the floor (-80 dBFS), 1 at full scale.
    private var fraction: Double {
        max(0, min(1, (dbfs - AudioLevel.floor) / -AudioLevel.floor))
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(Theme.small)
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.15))
                    Capsule()
                        .fill(AudioLevel.isSound(dbfs) ? Color.green : Color.secondary.opacity(0.5))
                        .frame(width: active ? geo.size.width * fraction : 0)
                }
            }
            .frame(height: 5)
        }
        .animation(reduceMotion ? nil : .linear(duration: 0.1), value: dbfs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) level")
        .accessibilityValue(AudioLevel.isSound(dbfs) && active ? "hearing sound" : "silent")
    }
}

/// Shown when other apps have been silent for a while: most often the capture
/// permission is missing, and macOS then hands back silence instead of an error.
struct SilenceWarning: View {
    var body: some View {
        WarningRow(text: "The call is silent.",
                   detail: "\"Call\" only hears audio this Mac plays. If a call is playing here, allow Tito in Screen & System Audio Recording, then start again.",
                   action: ("Open Settings", OverlayView.openAudioSettings))
            .padding(.horizontal, Theme.s3)
            .padding(.bottom, Theme.s2)
    }
}

/// Per stream, while listening: how loud it is, the Mac's own volume for it (mic or speakers),
/// and Tito's boost. The Mac's volume changes what everyone hears (your mic in the call) or what
/// you hear (speakers); the boost changes only what Tito hears.
struct AudioControls: View {
    @ObservedObject var live: LiveNumbers
    @ObservedObject var volume: SystemVolume
    @ObservedObject var settings: AppSettings
    let active: Bool

    var body: some View {
        VStack(spacing: Theme.s2) {
            row(label: "Room", level: live.me, symbol: "mic.fill", mac: volume.input,
                macHelp: "Your Mac's microphone volume: what everyone in the call hears from you",
                set: volume.setInput, boost: $settings.roomBoost)
            row(label: "Call", level: live.others, symbol: "speaker.wave.2.fill", mac: volume.output,
                macHelp: "Your Mac's speaker volume: what you hear. Tito hears the call before this volume.",
                set: volume.setOutput, boost: $settings.callBoost)
        }
        .padding(.horizontal, Theme.s3)
        .padding(.bottom, Theme.s2)
    }

    private func row(label: String, level: Double, symbol: String, mac: Float?, macHelp: String,
                     set: @escaping (Float) -> Void, boost: Binding<Double>) -> some View {
        HStack(spacing: Theme.s2) {
            Meter(label: label, dbfs: level, active: active)
                .frame(minWidth: 90)
                .layoutPriority(-1)  // the meter gives up width first; the controls stay whole
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 16).accessibilityHidden(true)
                if let mac {
                    Slider(value: Binding(get: { Double(mac) }, set: { set(Float($0)) }), in: 0...1)
                        .controlSize(.small)
                        .frame(width: 96)
                        .accessibilityLabel(label == "Room" ? "Microphone volume" : "Speaker volume")
                    Text("\(Int((mac * 100).rounded()))%").font(Theme.small).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                } else {
                    Button("Sound settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") { NSWorkspace.shared.open(url) }
                    }
                    .controlSize(.small)
                }
            }
            .help(macHelp)
            Menu {
                Picker("Boost for Tito", selection: boost) {
                    Text("Off").tag(1.0)
                    Text("+6 dB").tag(2.0)
                    Text("+12 dB").tag(4.0)
                }
                .pickerStyle(.inline)
            } label: {
                Text(boost.wrappedValue >= 4 ? "+12 dB" : boost.wrappedValue >= 2 ? "+6 dB" : "Boost off")
                    .font(Theme.small)
                    .foregroundStyle(boost.wrappedValue > 1 ? Color.primary : Color.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Boost \(label) for Tito")
            .help("Makes this stream louder for Tito only, for clearer transcription. Your Mac and the call aren't affected.")
        }
    }
}
