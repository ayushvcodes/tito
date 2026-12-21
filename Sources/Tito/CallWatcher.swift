import CoreAudio
import Foundation
import TitoCore

/// Watches which apps use the microphone and play sound (Core Audio's process list), every 2 s.
/// While Tito listens, it reminds you that it still is, after a call ends or a long silence
/// (see ListeningReminders): a macOS notification with Stop listening, and a banner in the
/// window. It never stops by itself. With "Start listening when a call begins" on, it starts
/// listening when a call app takes the microphone.
@MainActor
final class CallWatcher: ObservableObject {
    /// The latest reminder, for the banner. Nil while a call is on or Tito isn't listening.
    @Published private(set) var reminder: String?
    /// Whether macOS lets Tito show reminders; nil until the first time you start listening.
    @Published private(set) var notificationsAllowed: Bool?
    private var reminders = ListeningReminders()
    private var lastCall: String?
    private var timer: Timer?
    private let ownPID = getpid()
    /// Also used for shortcut notices (AppModel); one object, as macOS allows one delegate.
    let notifications = ReminderNotifications()

    var isListening: () -> Bool = { false }
    var lastSpeech: () -> Date = { Date() }
    var autoStart: () -> Bool = { false }
    var start: () -> Void = {}
    var stop: () -> Void = {}

    func begin() {
        notifications.onStop = { [weak self] in self?.stop() }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    /// A new session (by hand, or when a call begins): forget the last one's call and reminders,
    /// and have macOS ask about notifications now, while you're at the screen.
    func reset() {
        reminders = ListeningReminders()
        reminder = nil
        Task { notificationsAllowed = await notifications.allowed() }
    }

    private func poll() {
        let call = CallSignal.call(in: Self.audioApps(), ownPID: ownPID)
        let previous = lastCall
        if call != previous {
            AudioLog.note(call.map { "Call detected: \($0) is using the microphone or playing call audio" }
                          ?? "Call app released: \(previous ?? "") no longer uses the microphone")
        }
        lastCall = call
        // Turned on in System Settings during a meeting: the warning goes away within 2 s.
        if notificationsAllowed == false, isListening() {
            Task { notificationsAllowed = await notifications.allowed() }
        }

        guard isListening() else {
            if reminder != nil { reminder = nil }
            if call != nil, previous == nil, autoStart() {
                AudioLog.note("Starting to listen: a call began in \(call ?? "")")
                reset()
                start()
            }
            return
        }
        if call != nil, reminder != nil { reminder = nil }
        guard let due = reminders.update(call: call, previousCall: call == nil ? previous : nil,
                                         lastSpeech: lastSpeech(), now: Date()) else { return }
        let text: String
        switch due {
        case .callEnded(let app, let minutes):
            text = "Your \(app) call seems to have ended \(minutes == 1 ? "a minute" : "\(minutes) minutes") ago. Tito is still listening."
        case .silent(let minutes):
            text = "Tito has heard nothing for \(minutes) minutes and is still listening."
        }
        reminder = text
        AudioLog.note("Reminder: \(text)")
        notifications.post(text)
    }

    // MARK: - Core Audio

    /// Every app Core Audio knows to be using audio, with whether it records and plays.
    static func audioApps() -> [AudioApp] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard let bundle = string(id, kAudioProcessPropertyBundleID), !bundle.isEmpty else { return nil }
            return AudioApp(bundleID: bundle, pid: int32(id, kAudioProcessPropertyPID) ?? 0,
                            usesMicrophone: (uint32(id, kAudioProcessPropertyIsRunningInput) ?? 0) != 0,
                            playsSound: (uint32(id, kAudioProcessPropertyIsRunningOutput) ?? 0) != 0)
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var a = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func int32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Int32? {
        var a = address(selector)
        var value: Int32 = 0
        var size = UInt32(MemoryLayout<Int32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr ? value : nil
    }
}

import AppKit
import SwiftUI

/// The latest reminder, with Stop listening. With `showsNotificationsOff`, also says so while you
/// listen with notifications turned off, since then a reminder can't reach you outside this window.
struct ListeningReminderBanner: View {
    @ObservedObject var calls: CallWatcher
    let stop: () -> Void
    var showsNotificationsOff = false

    var body: some View {
        if let text = calls.reminder {
            WarningRow(text: text, action: ("Stop listening", stop))
        } else if showsNotificationsOff, calls.notificationsAllowed == false, calls.isListening() {
            WarningRow(text: "Reminders are off. Tito can't tell you it's still listening after a call ends.",
                       action: ("Turn on", Self.openNotificationSettings))
        }
    }

    static func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=dev.ayvy.Tito") {
            NSWorkspace.shared.open(url)
        }
    }
}
