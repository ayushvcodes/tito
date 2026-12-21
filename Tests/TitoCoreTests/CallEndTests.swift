@testable import TitoCore
import Foundation

private let me: Int32 = 100
private func app(_ id: String, pid: Int32 = 1, mic: Bool = false, sound: Bool = false) -> AudioApp {
    AudioApp(bundleID: id, pid: pid, usesMicrophone: mic, playsSound: sound)
}
private let t0 = Date(timeIntervalSince1970: 1_000)

let callEndTests: [TestCase] = [
    TestCase("CallEnd", "a call is on while another app holds the mic, or a call app plays sound") {
        expect(CallSignal.call(in: [app("com.tinyspeck.slackmacgap.helper", mic: true)], ownPID: me) == "Slack")
        expect(CallSignal.call(in: [app("us.zoom.xos", sound: true)], ownPID: me) == "Zoom", "muted Zoom still counts")
        expect(CallSignal.call(in: [app("com.google.Chrome.helper", mic: true)], ownPID: me) == "Google Chrome", "Meet in Chrome")
        expect(CallSignal.call(in: [app("com.google.Chrome.helper", sound: true)], ownPID: me) == nil, "a video in Chrome isn't a call")
        expect(CallSignal.call(in: [app("dev.ayvy.Tito", pid: me, mic: true)], ownPID: me) == nil, "Tito's own mic doesn't count")
        expect(CallSignal.call(in: [], ownPID: me) == nil)
    },
    TestCase("CallEnd", "Apple's speech engine, Siri and dictation are not calls; FaceTime and Safari are") {
        let speech = app("com.apple.CoreSpeech", pid: 7, mic: true)
        expect(CallSignal.call(in: [speech], ownPID: me) == nil, "Tito's own transcription isn't a call (4 Dec)")
        expect(CallSignal.call(in: [speech, app("com.google.Chrome.helper", mic: true)], ownPID: me) == "Google Chrome",
               "Meet in Chrome is found even when the speech engine is listed first")
        expect(CallSignal.call(in: [app("com.apple.assistantd", mic: true), app("com.apple.SpeechRecognitionCore.speechrecognitiond", mic: true)], ownPID: me) == nil)
        expect(CallSignal.call(in: [speech, app("com.apple.FaceTime", mic: true)], ownPID: me) == "FaceTime")
        expect(CallSignal.call(in: [speech, app("com.apple.WebKit.GPU", mic: true)], ownPID: me) == "Safari")
    },
    TestCase("CallEnd", "after a call ends: a reminder at 1 minute, then every 5, never a stop") {
        var r = ListeningReminders()
        let speech = t0
        expect(r.update(call: "Slack", previousCall: nil, lastSpeech: speech, now: t0) == nil)
        expect(r.update(call: nil, previousCall: "Slack", lastSpeech: speech, now: t0.addingTimeInterval(2)) == nil)
        expect(r.update(call: nil, previousCall: nil, lastSpeech: speech, now: t0.addingTimeInterval(61)) == nil, "59 s after")
        expect(r.update(call: nil, previousCall: nil, lastSpeech: speech, now: t0.addingTimeInterval(62)) == .callEnded(app: "Slack", minutes: 1))
        expect(r.update(call: nil, previousCall: nil, lastSpeech: speech, now: t0.addingTimeInterval(200)) == nil, "not again so soon")
        expect(r.update(call: nil, previousCall: nil, lastSpeech: speech, now: t0.addingTimeInterval(362)) == .callEnded(app: "Slack", minutes: 6))
    },
    TestCase("CallEnd", "the call coming back stops the reminders") {
        var r = ListeningReminders()
        _ = r.update(call: nil, previousCall: "Zoom", lastSpeech: t0, now: t0)
        _ = r.update(call: "Zoom", previousCall: nil, lastSpeech: t0, now: t0.addingTimeInterval(30))
        expect(r.update(call: "Zoom", previousCall: nil, lastSpeech: t0, now: t0.addingTimeInterval(3_000)) == nil)
        expect(r.ended == nil)
    },
    TestCase("CallEnd", "with no call: a reminder after 10 quiet minutes, then every 5; speech resets it") {
        var r = ListeningReminders()
        expect(r.update(call: nil, previousCall: nil, lastSpeech: t0, now: t0.addingTimeInterval(599)) == nil)
        expect(r.update(call: nil, previousCall: nil, lastSpeech: t0, now: t0.addingTimeInterval(600)) == .silent(minutes: 10))
        expect(r.update(call: nil, previousCall: nil, lastSpeech: t0, now: t0.addingTimeInterval(700)) == nil)
        expect(r.update(call: nil, previousCall: nil, lastSpeech: t0, now: t0.addingTimeInterval(900)) == .silent(minutes: 15))
        let spoke = t0.addingTimeInterval(950)
        expect(r.update(call: nil, previousCall: nil, lastSpeech: spoke, now: t0.addingTimeInterval(1_000)) == nil)
        expect(r.update(call: nil, previousCall: nil, lastSpeech: spoke, now: spoke.addingTimeInterval(600)) == .silent(minutes: 10))
    },
    TestCase("CallEnd", "no reminder during a call, however quiet") {
        var r = ListeningReminders()
        expect(r.update(call: "Slack", previousCall: nil, lastSpeech: t0, now: t0.addingTimeInterval(7_200)) == nil)
    },
    TestCase("CallEnd", "End meeting here drops later lines and answers, and shortens the meeting") {
        let lines = [0.0, 60, 1_140, 2_400].map { MeetingLine(speaker: .others, start: $0, end: $0 + 5, text: "at \($0)") }
        var answer = AnswerRecord(id: UUID(), kind: .check, subject: "s", question: nil, askedAt: 70, markdown: "m",
                                  error: nil, seconds: 3, createdAt: t0)
        let late = AnswerRecord(id: UUID(), kind: .ask, subject: "s", question: "q", askedAt: 2_401, markdown: "m",
                                error: nil, seconds: 3, createdAt: t0)
        answer.cost = "0.01"
        let r = MeetingRecord(id: UUID(), title: "t", startedAt: t0, duration: 4_247, createdAt: t0, updatedAt: t0,
                              lines: lines, answers: [answer, late])
        let ended = r.ended(afterLine: 2)!
        expect(ended.lines.count == 3 && ended.lines.last?.start == 1_140)
        expect(ended.answers == [answer] && ended.duration == 1_145)
        expect(r.ended(afterLine: 9) == nil)
    },
]

let providerTests: [TestCase] = [
    TestCase("Providers", "the helper's provider file decodes, and never carries a key") {
        let json = #"{"claude": {"label": "Claude (Anthropic API key)", "kind": "acp", "keyName": "Anthropic API key", "keySet": true, "ready": true, "models": [{"id": "sonnet", "name": "Sonnet 5.5"}]}, "antigravity": {"installProblem": "Antigravity isn't installed."}}"#
        let s = ProviderStatuses.decode(Data(json.utf8))
        expect(s["claude"]?.keySet == true && s["claude"]?.models?.first?.name == "Sonnet 5.5")
        expect(s["antigravity"]?.installProblem == "Antigravity isn't installed.")
        expect(ProviderStatuses.decode(Data("not json".utf8)).isEmpty)
    },
    TestCase("Providers", "ids match the helper's, and only Claude Code uses a subscription") {
        expect(Provider.allCases.map(\.rawValue) == ["claude-subscription", "claude", "codex", "openrouter", "gemini", "antigravity"])
        expect(Provider.allCases.filter(\.isSubscription) == [.claudeSubscription])
    },
]
