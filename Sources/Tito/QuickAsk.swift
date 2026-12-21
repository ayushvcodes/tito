import Foundation
import TitoCore

/// ⌥⌘E and ⌥⌘K from any app (5 Dec).
///
/// Which meeting: a saved meeting open in Tito's window, at full size, is asked about when you
/// aren't listening, or when lines are selected in it. Otherwise it's the live meeting (also
/// the one just stopped, until you start listening again).
///
/// When the shortcut can't act, a notification says why and what to do. Before, it brought up
/// the window with the reason in small print, which looked like nothing had happened.
extension AppModel {
    func quickAsk(_ kind: AskRequest.Kind) {
        let quick = settings.quickWindow
        let keys = settings.shortcuts.combo(for: kind == .check ? .checkRecent : .explainRecent)?.display ?? "the shortcut"
        let listening = session.state == .listening

        if let front = savedInFront, !listening || !front.selection.isEmpty {
            let lines = saved.frontSubject(window: quick)
            if lines.isEmpty {
                let title = library.load(front.meetingID)?.title ?? "this meeting"
                tell("Select some lines first",
                     "Select the lines in “\(title)” you want \(kind == .check ? "checked" : "explained"), then press \(keys). Or play its audio: \(keys) then asks about the \(TimeText.span(quick)) before where it is.",
                     meeting: front.meetingID)
                return
            }
            if let problem = saved.ask(kind, meeting: front.meetingID, lines: lines) {
                tell(problem.hasPrefix("Answers") ? firstSentence(problem) : "Couldn't ask", problem, meeting: front.meetingID)
                return
            }
            window.showForAnswer()
            return
        }

        if let reason = answersUnavailableReason {
            tell(firstSentence(reason), reason)
        } else if session.transcript.lines.isEmpty, !listening {
            tell("Tito isn't listening",
                 "Start listening, then press \(keys). For a past meeting, open it in Tito, select lines, then press \(keys).",
                 offerStart: true)
        } else if session.transcript.lines.isEmpty {
            tell("Nothing has been said yet", "Press \(keys) once someone has spoken.")
        } else {
            window.showForAnswer()
            ask.ask(kind, about: [], window: quick)
        }
    }

    /// A click on a notice: Tito at full size, on the saved meeting it was about if any. Posted
    /// after a moment, so a window that was closed has opened and can show the page.
    func openFromNotice(_ meeting: UUID?) {
        openMainWindow()
        window.showFull()
        guard let meeting else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NotificationCenter.default.post(name: .titoOpenMeeting, object: meeting)
        }
    }

    /// "Answers are off. Turn them on to ask." → "Answers are off", for a notification's title.
    private func firstSentence(_ text: String) -> String {
        text.components(separatedBy: ". ").first ?? text
    }

    /// The saved meeting on screen in Tito's window, at full size, or nil.
    private var savedInFront: SavedAskController.Front? {
        guard let front = saved.front, let w = window.window, w.isVisible, !w.isMiniaturized, !window.meeting else { return nil }
        return front
    }

    /// A notification; without permission for one, the reason on the meeting's page, or the
    /// window with the reason in its ask bar.
    private func tell(_ title: String, _ body: String, offerStart: Bool = false, meeting: UUID? = nil) {
        calls.notifications.notice(title, body, offerStart: offerStart, meeting: meeting) { [weak self] in
            guard let self else { return }
            if let meeting { self.saved.problem[meeting] = body }
            self.window.showForAnswer()
        }
    }
}
