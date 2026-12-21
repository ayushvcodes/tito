import AppKit
import Foundation
import TitoCore

/// Runs one listening session: permissions, the two audio streams, the two
/// transcribers and the live transcript. The app saves it as a meeting every minute
/// while listening and once more at the end (`onSave`).
@MainActor
final class SessionController: ObservableObject {
    enum State: Equatable {
        case idle
        case preparing(String)
        case listening
        case stopping
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var transcript = TranscriptStore()
    /// Fast-changing numbers (levels 10 times a second, latency after every update) live in
    /// their own object, so only the views that show them redraw. When they lived here, every
    /// window watching the session redrew 10 times a second, and the main window froze
    /// (26 Nov: the sidebar re-sorted 1,300 pipeline PRs on each redraw).
    let live = LiveNumbers()
    /// Tito's own boost per stream, set from Settings (Off, +6 dB, +12 dB).
    let boosts = Boosts()
    /// True after 15 s of listening with no sound at all from other apps.
    @Published private(set) var othersSilent = false
    @Published private(set) var othersAudio = "off"
    /// Set when a stream stops transcribing mid-meeting, so the app can say so.
    @Published private(set) var problem: String?
    /// Wired by the app to Settings > General > "Cancel echo from your speakers".
    var echoCancellation: () -> Bool = { true }
    /// The names spoken text is corrected to ("acme cloud" -> "AcmeCloud").
    private var terms: [String] = []
    private var updates: AsyncStream<TranscriptUpdate>.Continuation?
    private var updatesTask: Task<Void, Never>?
    /// The saved meeting this session writes to.
    private(set) var meetingID = UUID()
    private(set) var startedAt = Date()
    /// Called with the transcript so far: every minute while listening, and at the end.
    var onSave: ((_ id: UUID, _ startedAt: Date, _ duration: Double, _ transcript: TranscriptStore) -> Void)?
    /// After Stop and the meeting's last save (notes are written then).
    var onStopped: ((_ id: UUID) -> Void)?
    private var saveTask: Task<Void, Never>?

    private var meter = LatencyMeter()
    /// Extra words for the speech engine; the app wires this to the repo index.
    var extraVocabulary: () -> [String] = { [] }
    /// Names typed in Settings (people, partners, products); they go to the engine first.
    var names: () -> [String] = { [] }
    /// Fixes kept for future meetings, applied to each settled line.
    var futureFixes: () -> [FutureFix] = { [] }
    /// Adds a fix to that list ("Also fix in future meetings").
    var rememberFix: (FutureFix) -> Void = { _ in }
    /// Words fixed by hand in this meeting, saved with it so a rebuild of the transcript keeps them.
    private(set) var fixes: [TranscriptFix] = []
    /// Lines deleted by hand in this meeting (speaker and times), saved with it so a rebuild of
    /// the transcript leaves them out.
    private(set) var removals: [TranscriptRemoval] = []
    /// The last deletion, for the Undo bar; cleared when a meeting starts.
    @Published private(set) var lastDeletion: LiveDeletion?
    /// Where meeting audio is saved, or nil when "Keep meeting audio" is off.
    var audioFolder: () -> MeetingAudioFolder? = { nil }
    private var recorders: [MeetingAudioRecorder] = []
    private var clock = SessionClock()

    /// When the transcript last gained a settled line, or listening began: the reminders' clock.
    private(set) var lastSpeechAt = Date()
    /// Shown while one side has delivered no audio for 2 s; cleared when it comes back.
    @Published private(set) var audioWarning: String?
    /// When each side was last rebuilt because its audio stopped, so retries come every 5 s.
    private var recoveredAt: [Speaker: Date] = [:]
    private var mic: MicCapture?
    private var system: SystemAudioCapture?
    private var meTranscriber: LiveTranscriber?
    private var othersTranscriber: LiveTranscriber?
    private let levels = LevelMonitor()
    private var levelTask: Task<Void, Never>?

    var isRunning: Bool {
        switch state {
        case .preparing, .listening, .stopping: true
        default: false
        }
    }

    func start() {
        guard !isRunning else { return }
        AudioLog.note("Listening started. Input: \(AudioLog.defaultDeviceName(input: true)); output: \(AudioLog.defaultDeviceName(input: false)); microphone level \(AudioLog.inputVolume().map { "\(Int(($0 * 100).rounded()))%" } ?? "not settable")")
        transcript = TranscriptStore()
        fixes = []
        removals = []
        lastDeletion = nil
        audioWarning = nil
        recoveredAt = [:]
        lastSpeechAt = Date()
        meter = LatencyMeter()
        meetingID = UUID()
        levels.reset()
        othersSilent = false
        publishStats(force: true)
        state = .preparing("Asking for microphone access…")

        Task {
            do {
                try await begin()
                state = .listening
                watchLevels()
                autosave()
            } catch {
                await teardown()
                state = .failed(error.localizedDescription)
            }
        }
    }

    func stop() {
        guard state == .listening else { return }
        AudioLog.note("Listening stopped")
        state = .stopping
        Task {
            await teardown()
            save()
            state = .idle
            onStopped?(meetingID)
        }
    }

    /// Seconds since this meeting started, or 0 when not listening.
    func elapsed() -> Double {
        isRunning ? clock.now() : 0
    }

    /// The words the engine is given: names (Settings, then GitHub), then repo terms, 100 at most.
    func currentVocabulary() -> [String] {
        MeetingVocabulary.build(names: names(), terms: Vocabulary.phase0 + extraVocabulary())
    }

    // MARK: - Steps

    private func begin() async throws {
        guard await MicCapture.requestPermission() else {
            throw NSError(domain: "Tito", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Microphone access is off. Turn it on in System Settings > Privacy & Security > Microphone.",
            ])
        }

        state = .preparing("Checking the on-device speech model…")
        let locale = try await TranscriberEngine.speech.prepare(locale: Locale(identifier: "en-US")) { message in
            Task { @MainActor in self.state = .preparing(message) }
        }

        state = .preparing("Starting speech-to-text…")
        clock = SessionClock()
        startedAt = Date()
        // One ordered stream into the main actor: a Task per update could run out of order, so a
        // volatile result could overwrite the final one that came after it (26 Nov review).
        let (stream, continuation) = AsyncStream<TranscriptUpdate>.makeStream(bufferingPolicy: .unbounded)
        updates = continuation
        updatesTask = Task { @MainActor [weak self] in
            for await update in stream { self?.receive(update) }
        }
        let onUpdate: @Sendable (TranscriptUpdate) -> Void = { continuation.yield($0) }
        let onEnd: @Sendable (Error) -> Void = { [weak self] error in
            Task { @MainActor in
                guard let self, self.state == .listening else { return }
                self.problem = "Transcription stopped: \(error.localizedDescription). Stop and start listening again."
            }
        }

        let vocabulary = currentVocabulary()
        terms = vocabulary
        problem = nil
        let folder = audioFolder()
        // The meeting's folder in ~/Documents/Tito, named by when it started (MeetingFolders).
        folder?.prepare(meetingID, title: AppModel.defaultTitle(startedAt), startedAt: startedAt)
        let meRecorder = folder.map { MeetingAudioRecorder(folder: $0, meeting: meetingID, speaker: .me) }
        let othersRecorder = folder.map { MeetingAudioRecorder(folder: $0, meeting: meetingID, speaker: .others) }
        recorders = [meRecorder, othersRecorder].compactMap { $0 }
        let me = LiveTranscriber(speaker: .me)
        let others = LiveTranscriber(speaker: .others)
        try await me.start(locale: locale, vocabulary: vocabulary, clock: clock, record: meRecorder?.append,
                           onUpdate: onUpdate, onEnd: onEnd)
        try await others.start(locale: locale, vocabulary: vocabulary, clock: clock, record: othersRecorder?.append,
                               onUpdate: onUpdate, onEnd: onEnd)
        meTranscriber = me
        othersTranscriber = others

        state = .preparing("Starting the microphone…")
        let mic = MicCapture()
        let levels = self.levels
        let boosts = self.boosts
        try mic.start(echoCancellation: echoCancellation()) { buffer, hostTime in
            let buffer = Boosts.apply(boosts.gain(for: .me), to: buffer)
            levels.record(buffer, from: .me)
            me.feed(buffer, hostTime: hostTime)
        }
        self.mic = mic

        // Meeting audio is optional: if the tap fails, keep going with the mic only and say so.
        state = .preparing("Starting meeting audio capture…")
        let system = SystemAudioCapture()
        do {
            try system.start { buffer, hostTime in
                let buffer = Boosts.apply(boosts.gain(for: .others), to: buffer)
                levels.record(buffer, from: .others)
                others.feed(buffer, hostTime: hostTime)
            }
            self.system = system
            othersAudio = "on"
        } catch {
            othersAudio = "off: \(error.localizedDescription)"
            AudioLog.note("Call: meeting audio capture failed to start: \(error)")
        }
    }

    private func teardown() async {
        saveTask?.cancel()
        saveTask = nil
        levelTask?.cancel()
        levelTask = nil
        audioWarning = nil
        live.me = AudioLevel.floor
        live.others = AudioLevel.floor
        mic?.stop()
        system?.stop()
        mic = nil
        system = nil
        await meTranscriber?.stop()
        await othersTranscriber?.stop()
        meTranscriber = nil
        othersTranscriber = nil
        for recorder in recorders { recorder.finish() }
        recorders = []
        updates?.finish()
        updates = nil
        await updatesTask?.value
        updatesTask = nil
        othersAudio = "off"
    }

    private func receive(_ update: TranscriptUpdate) {
        // Settled text is cleaned once: fillers out, spoken names back to written ones.
        let update = update.isFinal ? TranscriptUpdate(
            speaker: update.speaker,
            text: WordFix.applyAll(futureFixes(), to: SpokenVocabulary.correct(FillerWords.strip(update.text), terms: terms)),
            isFinal: true, audioStart: update.audioStart, audioEnd: update.audioEnd, receivedAt: update.receivedAt
        ) : update
        transcript.apply(update)
        if update.isFinal, !update.text.trimmingCharacters(in: .whitespaces).isEmpty { lastSpeechAt = Date() }
        meter.record(update)
        publishStats()
    }

    private func watchLevels() {
        let since = Date()
        var gaps: [Speaker: Bool] = [:]
        var lastVolume = AudioLog.inputVolume()
        var tick = 0
        levelTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self else { return }
                tick += 1
                if tick % 10 == 0 { self.logAudioHealth(gaps: &gaps, lastVolume: &lastVolume) }
                let reading = self.levels.read()
                self.live.me = reading.me
                self.live.others = reading.others
                let silent = !reading.othersEverHeard && Date().timeIntervalSince(since) > 15
                if silent != self.othersSilent {  // publish only on change
                    self.othersSilent = silent
                    // macOS gives silence both when nothing is playing and when Tito isn't allowed
                    // to hear other apps, so say what's known, not "on" (26 Nov review).
                    if self.system != nil {
                        self.othersAudio = silent
                            ? "on, but hearing only silence. If a call is playing, allow Tito in System Settings > Privacy & Security > Screen & System Audio Recording."
                            : "on, hearing audio"
                    }
                }
            }
        }
    }

    /// Once a second while listening: a side that stops delivering audio for 2 s, and when it
    /// comes back; and any change to the microphone level, with the app in front at the time.
    /// The tap delivers silence as audio, so a Call gap means the capture itself stopped.
    private func logAudioHealth(gaps: inout [Speaker: Bool], lastVolume: inout Float?) {
        guard state == .listening else { return }
        let sides: [(Speaker, AudioArrivals?)] = [(.me, mic?.arrivals), (.others, system?.arrivals)]
        for (speaker, arrivals) in sides {
            guard let gap = arrivals?.secondsSinceLast else { continue }
            let stalled = gap > 2
            if stalled != (gaps[speaker] ?? false) {
                gaps[speaker] = stalled
                AudioLog.note(stalled
                    ? "\(speaker.label): NO AUDIO for \(Int(gap)) s (input \(AudioLog.defaultDeviceName(input: true)), output \(AudioLog.defaultDeviceName(input: false)))"
                    : "\(speaker.label): audio is arriving again")
            }
            // Rebuild a side that has gone quiet, at most every 5 s. A restart after a device
            // change can report success and still deliver nothing (1 Dec).
            if stalled, Date().timeIntervalSince(recoveredAt[speaker] ?? .distantPast) >= 5 {
                recoveredAt[speaker] = Date()
                switch speaker {
                case .me: mic?.rebuild(reason: "no audio for \(Int(gap)) s")
                case .others: system?.rebuild(reason: "no audio for \(Int(gap)) s")
                }
            }
        }
        let quiet = sides.filter { gaps[$0.0] == true }.map(\.0)
        let warning: String? = quiet.isEmpty ? nil
            : quiet.count == 2 ? "Tito isn't receiving any audio. Reconnecting…"
            : quiet[0] == .me ? "Tito lost your microphone (Room). Reconnecting…"
            : "Tito lost the call audio (Call). Reconnecting…"
        if warning != audioWarning { audioWarning = warning }
        let volume = AudioLog.inputVolume()
        if let volume, let last = lastVolume, abs(volume - last) >= 0.01 {
            AudioLog.note("Microphone level changed from \(Int((last * 100).rounded()))% to \(Int((volume * 100).rounded()))% (app in front: \(AudioLog.frontApp))")
        }
        if volume != nil { lastVolume = volume }
    }

    private var statsPublishedAt = Date.distantPast

    /// At most once a second: computing the stats sorts every sample so far.
    private func publishStats(force: Bool = false) {
        guard force || Date().timeIntervalSince(statsPublishedAt) >= 1 else { return }
        statsPublishedAt = Date()
        live.firstText = meter.stats(for: .volatile)
        live.finalText = meter.stats(for: .final)
    }

    /// A fix typed during the meeting (right-click a line, Fix…): the line's new text, or with
    /// `everywhere` the changed words in every settled line. Returns what changed, or nil.
    @discardableResult
    func fixLine(_ id: Int, to newText: String, everywhere: Bool) -> FutureFix? {
        guard let line = transcript.lines.first(where: { $0.id == id }), line.isFinal,
              let change = WordFix.change(from: line.text, to: newText), !change.from.isEmpty else { return nil }
        if everywhere {
            transcript.replaceEverywhere(change.from, with: change.to)
        } else {
            transcript.setText(newText.trimmingCharacters(in: .whitespacesAndNewlines), ofLine: id)
        }
        fixes.append(TranscriptFix(from: change.from, to: change.to, speaker: line.speaker, start: line.audioStart, everywhere: everywhere))
        save()
        return FutureFix(from: change.from, to: change.to)
    }

    /// Deletes settled lines during the meeting (right-click › Delete). Returns what was taken,
    /// for Undo, or nil when none of them could be deleted (unsettled text can't be).
    func deleteLines(_ ids: Set<Int>) -> LiveDeletion? {
        let removed = transcript.removeLines(ids: ids)
        guard !removed.isEmpty else { return nil }
        let added = removed.map { TranscriptRemoval(speaker: $0.line.speaker, start: $0.line.audioStart, end: $0.line.audioEnd) }
        removals += added
        save()
        let deletion = LiveDeletion(lines: removed, removals: added)
        lastDeletion = deletion
        return deletion
    }

    func dismissDeletion() { lastDeletion = nil }

    /// Undo: the lines come back where they were, and the meeting stops leaving them out.
    func undoDelete(_ deleted: LiveDeletion) {
        transcript.restore(deleted.lines)
        removals.removeAll { deleted.removals.contains($0) }
        if lastDeletion == deleted { lastDeletion = nil }
        save()
    }

    private func save() {
        guard !transcript.lines.isEmpty else { return }
        onSave?(meetingID, startedAt, Date().timeIntervalSince(startedAt), transcript)
    }

    private func autosave() {
        saveTask = Task { [weak self] in
            // First save after 10 s, so the meeting shows up straight away; then every minute.
            var wait: UInt64 = 10_000_000_000
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: wait)
                wait = 60_000_000_000
                guard let self else { return }
                if self.state == .listening { self.save() }
            }
        }
    }
}

/// Numbers that change many times a second while listening: audio levels and how fast words
/// appear. Observed only by the meters and Diagnostics.
@MainActor
final class LiveNumbers: ObservableObject {
    @Published var me = AudioLevel.floor
    @Published var others = AudioLevel.floor
    @Published var firstText = LatencyMeter.Stats.empty
    @Published var finalText = LatencyMeter.Stats.empty
}
