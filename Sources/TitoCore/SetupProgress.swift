import Foundation

/// Setup's four steps (21 Dec). Each is done or not from what's true now, so the wizard opens at
/// the first one left, with the others already ticked, never back at the start: it can be left
/// at any point and opened again from the sidebar or the Help menu.
public enum SetupStep: Int, CaseIterable, Sendable {
    case microphone, callAudio, notes, code

    public var title: String {
        switch self {
        case .microphone: "Microphone"
        case .callAudio: "Call audio"
        case .notes: "Notes and answers"
        case .code: "Your code"
        }
    }

    /// What the step is for. Notes need the helper and an agent, not a repos folder, so the
    /// optional step comes last (before 21 Dec it came third, before the one notes depend on).
    public var need: String {
        switch self {
        case .microphone, .callAudio: "Required for transcripts"
        case .notes: "Required for notes"
        case .code: "Optional"
        }
    }

    public var isOptional: Bool { self == .code }

    /// What skipping it costs, said beside Skip.
    public var skipCost: String {
        switch self {
        case .microphone: "If you skip this, Tito does not write down what you say."
        case .callAudio: "If you skip this, Tito does not write down what other people say."
        case .notes: "If you skip this, you get transcripts only. You get no notes and no answers."
        case .code: "If you skip this, answers do not use your code."
        }
    }
}

/// Where setup stands: each step done or not, and inside a step, which part is open.
public struct SetupProgress: Sendable, Equatable {
    public let heardRoom: Bool
    public let heardCall: Bool
    public let checklist: AnswersChecklist

    public init(heardRoom: Bool, heardCall: Bool, checklist: AnswersChecklist) {
        self.heardRoom = heardRoom
        self.heardCall = heardCall
        self.checklist = checklist
    }

    /// The parts of a step that has several: Notes and answers has Apple's tools, the helper and
    /// the agent; Your code has the repos folder.
    public func parts(_ step: SetupStep) -> [AnswersChecklist.Line] {
        switch step {
        case .notes: [checklist.tools, checklist.helper] + checklist.agentChecks
        case .code: [checklist.repos]
        case .microphone, .callAudio: []
        }
    }

    public func isDone(_ step: SetupStep) -> Bool {
        switch step {
        case .microphone: heardRoom
        case .callAudio: heardCall
        case .notes, .code: parts(step).allSatisfy { $0.state == .ok }
        }
    }

    /// "1 of 3 done", for a step with several parts; nil for one without.
    public func partsDone(_ step: SetupStep) -> (done: Int, of: Int)? {
        let lines = parts(step)
        guard lines.count > 1 else { return nil }
        return (lines.filter { $0.state == .ok }.count, lines.count)
    }

    /// Where the wizard opens: the first step not done, in order; nil when all are, for the summary.
    public var firstOpen: SetupStep? { SetupStep.allCases.first { !isDone($0) } }

    /// Every step needed to transcribe and to write notes is done.
    public var neededDone: Bool { SetupStep.allCases.filter { !$0.isOptional }.allSatisfy(isDone) }

    /// Which part of a list is open: the first one not done, or nil when all are. The others fold.
    public static func openPart(_ lines: [AnswersChecklist.Line]) -> Int? {
        lines.firstIndex { $0.state != .ok }
    }
}
