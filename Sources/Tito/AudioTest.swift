import AppKit
import TitoCore
import SwiftUI

/// Runs the two audio streams with meters only (no transcription), for setup.
@MainActor
final class AudioTest: ObservableObject {
    @Published private(set) var levels = (me: AudioLevel.floor, others: AudioLevel.floor)
    @Published private(set) var heardRoom = false
    @Published private(set) var heardCall = false
    @Published private(set) var running = false
    private let monitor = LevelMonitor()
    private var mic: MicCapture?
    private var system: SystemAudioCapture?
    private var task: Task<Void, Never>?
    /// Bumped by stop(): a start still waiting for mic permission sees it changed and doesn't
    /// turn the mic on after the setup window closed (26 Nov review).
    private var generation = 0

    func start() {
        guard !running else { return }
        running = true
        generation += 1
        let mine = generation
        Task {
            guard await MicCapture.requestPermission() else { running = false; return }
            guard mine == generation, running else { return }  // stopped while asking
            let monitor = self.monitor
            let mic = MicCapture()
            try? mic.start { buffer, _ in monitor.record(buffer, from: .me) }
            self.mic = mic
            let system = SystemAudioCapture()
            if (try? system.start { buffer, _ in monitor.record(buffer, from: .others) }) != nil { self.system = system }
            // stop() cancels this loop, so it doesn't outlive the setup window.
            task = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    let r = self.monitor.read()
                    self.levels = (r.me, r.others)
                    if AudioLevel.isSound(r.me) { self.heardRoom = true }
                    if r.othersEverHeard { self.heardCall = true }
                }
            }
        }
    }

    func stop() {
        generation += 1
        task?.cancel()
        mic?.stop()
        system?.stop()
        mic = nil
        system = nil
        monitor.reset()
        running = false
    }
}
