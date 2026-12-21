import AVFoundation
import SwiftUI
import TitoCore

/// Plays a saved meeting like a music app: both recordings mixed (your mic and the call), as
/// heard, with play/pause, seeking, 5-second skips and speed. Each file sits on the meeting
/// clock at its own start time. Playing a selection marks it on the scrubber and pauses at its end.
@MainActor
final class MeetingPlayer: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var selection: (from: Double, to: Double)?
    @Published private(set) var problem: String?
    @Published var rate: Float = 1 { didSet { changeRate() } }
    /// While choosing what to keep in a trim: the stretch, shown on the scrubber with two handles.
    @Published var trimRange: (from: Double, to: Double)?

    private let engine = AVAudioEngine()
    private let submix = AVAudioMixerNode()
    private let pitch = AVAudioUnitTimePitch()   // speed without the chipmunk voice
    private var tracks: [(node: AVAudioPlayerNode, file: AVAudioFile, offset: Double)] = []
    private var base: Double = 0
    private var startedAt: Date?
    private var stopAt: Double?
    private var timer: Timer?
    /// Line times are rounded, and a recording's first line is timed from when listening began.
    static let padding: Double = 0.5

    var hasAudio: Bool { !tracks.isEmpty }

    func load(meeting: UUID, folder: MeetingAudioFolder, length: Double) {
        guard tracks.isEmpty else { return }
        engine.attach(submix)
        engine.attach(pitch)
        for speaker in Speaker.allCases {
            let url = folder.file(meeting, speaker)
            guard let file = try? AVAudioFile(forReading: url) else { continue }
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: submix, format: file.processingFormat)
            let offset = SavedAudio.startSeconds(url)
            tracks.append((node, file, offset))
            duration = max(duration, offset + Double(file.length) / file.processingFormat.sampleRate)
        }
        duration = max(duration, length)
        guard !tracks.isEmpty else { return }
        engine.connect(submix, to: pitch, format: nil)
        engine.connect(pitch, to: engine.mainMixerNode, format: nil)
        do { try engine.start() } catch {
            problem = "Couldn't open this meeting's audio: \(error.localizedDescription)"
            tracks = []
        }
    }

    func play(from: Double, to: Double) {
        let from = max(0, from - Self.padding), to = min(duration, to + Self.padding)
        selection = (from, to)
        stopAt = to
        seek(to: from, play: true)
    }

    func toggle() { isPlaying ? pause() : resume() }

    func resume() {
        if let stopAt, position >= stopAt - 0.05 { self.stopAt = nil; selection = nil }
        if position >= duration - 0.05 { position = 0 }
        seek(to: position, play: true)
    }

    func pause() {
        guard isPlaying else { return }
        position = current()
        tracks.forEach { $0.node.pause() }
        isPlaying = false
        startedAt = nil
        timer?.invalidate()
    }

    /// Pause and go back to the start of the selection, or of the meeting.
    func stop() {
        pause()
        tracks.forEach { $0.node.stop() }
        position = selection?.from ?? 0
        selection = nil
        stopAt = nil
    }

    func skip(by seconds: Double) { seek(to: min(duration, max(0, current() + seconds)), play: isPlaying) }

    func seek(to time: Double, play: Bool? = nil) {
        let shouldPlay = play ?? isPlaying
        if stopAt != nil, let s = selection, time > s.to || time < s.from { stopAt = nil; selection = nil }
        position = time
        problem = nil
        for track in tracks {
            track.node.stop()
            let sr = track.file.processingFormat.sampleRate
            let length = Double(track.file.length) / sr
            var begin = time - track.offset, delay = 0.0
            if begin < 0 { delay = -begin; begin = 0 }
            guard begin < length else { continue }
            let frames = AVAudioFrameCount((length - begin) * sr)
            guard frames > 0 else { continue }
            let when = delay > 0 ? AVAudioTime(sampleTime: AVAudioFramePosition(delay * sr), atRate: sr) : nil
            track.node.scheduleSegment(track.file, startingFrame: AVAudioFramePosition(begin * sr), frameCount: frames, at: when)
        }
        if shouldPlay {
            if !engine.isRunning { try? engine.start() }
            tracks.forEach { $0.node.play() }
            base = time
            startedAt = Date()
            isPlaying = true
            startTimer()
        } else {
            isPlaying = false
            startedAt = nil
        }
    }

    func close() { stop(); engine.stop() }

    /// Lets go of the audio files, so a trim can replace them and `load` read the new ones.
    func unload() {
        close()
        for track in tracks { engine.detach(track.node) }
        if submix.engine != nil { engine.detach(submix) }
        if pitch.engine != nil { engine.detach(pitch) }
        tracks = []
        duration = 0
        position = 0
        trimRange = nil
        problem = nil
    }

    private func current() -> Double {
        guard let startedAt else { return position }
        return base + Date().timeIntervalSince(startedAt) * Double(rate)
    }

    private func changeRate() {
        let now = current()
        pitch.rate = rate
        if isPlaying { base = now; startedAt = Date() }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying else { return }
                let now = self.current()
                if let stopAt = self.stopAt, now >= stopAt { self.pause(); self.position = stopAt }
                else if now >= self.duration { self.pause(); self.position = self.duration }
                else { self.position = now }
            }
        }
    }
}

/// The player pinned to the bottom of a saved meeting.
struct PlayerControls: View {
    @ObservedObject var player: MeetingPlayer
    /// Where Trim… starts its handles: the conversation, when Tito can tell (MeetingTrim.suggestion).
    var suggested: (from: Double, to: Double)? = nil
    /// Trims to the stretch between the handles. Nil hides Trim… (the meeting being recorded).
    var onTrim: ((Double, Double) -> Void)? = nil
    var trimming = false

    var body: some View {
        VStack(spacing: Theme.s2) {
            Scrubber(player: player)
            if let range = player.trimRange, let onTrim {
                HStack(spacing: Theme.s3) {
                    Text("Keep \(TimeText.clock(range.from))–\(TimeText.clock(range.to)) (\(TimeText.clock(range.to - range.from))). Drag the handles; the rest is removed, and the original is kept for 7 days.")
                        .font(Theme.small).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Cancel") { player.trimRange = nil }
                    Button(trimming ? "Trimming…" : "Trim") { onTrim(range.from, range.to) }
                        .buttonStyle(.borderedProminent)
                        .disabled(trimming)
                }
            }
            HStack(spacing: Theme.s4) {
                Button { player.skip(by: -5) } label: { Image(systemName: "gobackward.5") }
                    .help("Back 5 seconds").accessibilityLabel("Back 5 seconds")
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18 * Theme.scale)).frame(width: 28 * Theme.scale)
                }
                .help(player.isPlaying ? "Pause (Space)" : "Play (Space)")
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Button { player.skip(by: 5) } label: { Image(systemName: "goforward.5") }
                    .help("Forward 5 seconds").accessibilityLabel("Forward 5 seconds")
                Text("\(TimeText.clock(player.position)) / \(TimeText.clock(player.duration))")
                    .font(Theme.small).monospacedDigit().foregroundStyle(.secondary)
                if let s = player.selection {
                    Text("Selection \(TimeText.clock(s.from))–\(TimeText.clock(s.to))")
                        .font(Theme.small).monospacedDigit().foregroundStyle(Theme.signal)
                }
                Spacer()
                Picker("Speed", selection: $player.rate) {
                    Text("1×").tag(Float(1)); Text("1.5×").tag(Float(1.5)); Text("2×").tag(Float(2))
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 130 * Theme.scale).help("Playback speed")
                if onTrim != nil, player.trimRange == nil {
                    Button("Trim…") { player.trimRange = suggested ?? (0, player.duration) }
                        .help("Keep only part of this meeting: its transcript, answers and audio")
                }
                Button("Stop") { player.stop() }.help("Stop and go back to the start (Esc)")
            }
            .buttonStyle(.borderless)
            if let problem = player.problem { WarningRow(text: problem) }
        }
        .padding(.horizontal, Theme.s5)
        .padding(.vertical, Theme.s3)
        .background(.bar)
    }
}

/// The whole meeting as a line to click or drag along, with the selection marked on it.
private struct Scrubber: View {
    @ObservedObject var player: MeetingPlayer

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let k = player.duration > 0 ? w / player.duration : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12)).frame(height: 4)
                if let s = player.selection {
                    Rectangle().fill(Theme.signal.opacity(0.35))
                        .frame(width: max(2, (s.to - s.from) * k), height: 10).offset(x: s.from * k)
                }
                Capsule().fill(Theme.signal).frame(width: max(0, player.position * k), height: 4)
                Circle().fill(Theme.signal).frame(width: 12, height: 12)
                    .offset(x: max(0, min(w - 12, player.position * k - 6)))
                if let t = player.trimRange {
                    // What a trim removes, greyed out, and a handle at each end of what it keeps.
                    Rectangle().fill(Color.primary.opacity(0.25)).frame(width: max(0, t.from * k), height: 14)
                    Rectangle().fill(Color.primary.opacity(0.25)).frame(width: max(0, w - t.to * k), height: 14)
                        .offset(x: t.to * k)
                    ForEach([t.from, t.to], id: \.self) { edge in
                        RoundedRectangle(cornerRadius: 2).fill(Color.primary).frame(width: 4, height: 18)
                            .offset(x: max(0, min(w - 4, edge * k - 2)))
                    }
                }
            }
            .frame(height: 14)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                guard w > 0 else { return }
                let t = max(0, min(player.duration, v.location.x / w * player.duration))
                if let range = player.trimRange {
                    // Moves whichever handle is nearer; at least a second is always kept.
                    if abs(t - range.from) <= abs(t - range.to) {
                        player.trimRange = (min(t, range.to - 1), range.to)
                    } else {
                        player.trimRange = (range.from, max(t, range.from + 1))
                    }
                } else {
                    player.seek(to: t)
                }
            })
        }
        .frame(height: 14)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue("\(TimeText.clock(player.position)) of \(TimeText.clock(player.duration))")
        .accessibilityAdjustableAction { d in player.skip(by: d == .increment ? 5 : -5) }
    }
}
