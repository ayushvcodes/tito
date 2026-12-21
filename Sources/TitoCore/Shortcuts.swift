import Foundation

/// macOS virtual key codes (the ANSI layout's physical keys), as Carbon's kVK_* constants.
public enum KeyCode {
    public static let a: UInt16 = 0, s: UInt16 = 1, d: UInt16 = 2, f: UInt16 = 3, h: UInt16 = 4, g: UInt16 = 5
    public static let z: UInt16 = 6, x: UInt16 = 7, c: UInt16 = 8, v: UInt16 = 9, b: UInt16 = 11, q: UInt16 = 12
    public static let w: UInt16 = 13, e: UInt16 = 14, r: UInt16 = 15, y: UInt16 = 16, t: UInt16 = 17
    public static let one: UInt16 = 18, two: UInt16 = 19, three: UInt16 = 20, four: UInt16 = 21
    public static let o: UInt16 = 31, u: UInt16 = 32, i: UInt16 = 34, p: UInt16 = 35, l: UInt16 = 37
    public static let j: UInt16 = 38, k: UInt16 = 40, n: UInt16 = 45, m: UInt16 = 46
    public static let slash: UInt16 = 44, returnKey: UInt16 = 36, tab: UInt16 = 48, space: UInt16 = 49
    public static let delete: UInt16 = 51, escape: UInt16 = 53
    public static let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126

    static let names: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q",
        13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5",
        24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I",
        35: "P", 36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N",
        46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫", 53: "Esc",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        123: "←", 124: "→", 125: "↓", 126: "↑",
    ]
}

/// One key plus modifiers, e.g. ⌥⌘E.
public struct KeyCombo: Codable, Hashable, Sendable {
    public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let shift = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)
    }

    public var keyCode: UInt16
    public var modifiers: Modifiers

    public init(keyCode: UInt16, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// As macOS menus write it: ⌃⌥⇧⌘ then the key.
    public var display: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + (KeyCode.names[keyCode] ?? "Key \(keyCode)")
    }
}

/// Everything a shortcut can do. Global ones work from any app; in-app ones only while
/// Tito is focused and you aren't typing.
public enum ShortcutAction: String, CaseIterable, Codable, Sendable {
    case toggleListening, toggleOverlay, explainRecent, checkRecent, askRecent
    case moveUp, moveDown, extendUp, extendDown, toggleLine
    case explainSelection, checkSelection, askSelection, clearOrFold, copyAnswer, compactOverlay, expandedOverlay

    public enum Scope: Sendable { case global, inApp }

    public var scope: Scope {
        switch self {
        case .toggleListening, .toggleOverlay, .explainRecent, .checkRecent, .askRecent: .global
        default: .inApp
        }
    }

    public var title: String { title(quickWindow: AskBuilder.quickWindow) }

    /// The action's name, with the quick-question span the user chose ("the last 2 minutes").
    public func title(quickWindow: Double) -> String {
        let span = TimeText.span(quickWindow)
        return switch self {
        case .toggleListening: "Start or stop listening"
        case .toggleOverlay: "Show or hide Tito"
        case .explainRecent: "Explain the last \(span)"
        case .checkRecent: "Check the last \(span)"
        case .askRecent: "Ask about the last \(span)"
        case .moveUp: "Move up the transcript"
        case .moveDown: "Move down the transcript"
        case .extendUp: "Extend the selection up"
        case .extendDown: "Extend the selection down"
        case .toggleLine: "Select or unselect the current line"
        case .explainSelection: "Explain the selection"
        case .checkSelection: "Check the selection"
        case .askSelection: "Type a question about the selection"
        case .clearOrFold: "Clear the selection, or fold the newest answer"
        case .copyAnswer: "Copy the newest answer"
        case .compactOverlay: "Meeting size: compact"
        case .expandedOverlay: "Meeting size: with the transcript"
        }
    }

    public var defaultCombo: KeyCombo {
        let optCmd: KeyCombo.Modifiers = [.option, .command]
        switch self {
        case .toggleListening: return KeyCombo(keyCode: KeyCode.l, modifiers: optCmd)
        case .toggleOverlay: return KeyCombo(keyCode: KeyCode.o, modifiers: optCmd)
        case .explainRecent: return KeyCombo(keyCode: KeyCode.e, modifiers: optCmd)
        case .checkRecent: return KeyCombo(keyCode: KeyCode.k, modifiers: optCmd)
        case .askRecent: return KeyCombo(keyCode: KeyCode.a, modifiers: optCmd)
        case .moveUp: return KeyCombo(keyCode: KeyCode.up, modifiers: [])
        case .moveDown: return KeyCombo(keyCode: KeyCode.down, modifiers: [])
        case .extendUp: return KeyCombo(keyCode: KeyCode.up, modifiers: [.shift])
        case .extendDown: return KeyCombo(keyCode: KeyCode.down, modifiers: [.shift])
        case .toggleLine: return KeyCombo(keyCode: KeyCode.space, modifiers: [])
        case .explainSelection: return KeyCombo(keyCode: KeyCode.e, modifiers: [])
        case .checkSelection: return KeyCombo(keyCode: KeyCode.c, modifiers: [])
        case .askSelection: return KeyCombo(keyCode: KeyCode.slash, modifiers: [])
        case .clearOrFold: return KeyCombo(keyCode: KeyCode.escape, modifiers: [])
        case .copyAnswer: return KeyCombo(keyCode: KeyCode.c, modifiers: [.shift, .command])
        case .compactOverlay: return KeyCombo(keyCode: KeyCode.one, modifiers: [.command])
        case .expandedOverlay: return KeyCombo(keyCode: KeyCode.two, modifiers: [.command])
        }
    }
}

public enum ShortcutError: Error, Equatable {
    /// Another Tito action already uses these keys.
    case clash(ShortcutAction)
    /// A global shortcut without ⌘, ⌥ or ⌃ would fire while typing in any app.
    case needsModifier
}

/// The user's shortcuts: defaults, plus whatever they changed or turned off. Only the
/// changes are saved, so actions added in later versions arrive with their defaults.
public struct ShortcutSet: Codable, Equatable, Sendable {
    private var overrides: [String: KeyCombo] = [:]
    private var cleared: Set<String> = []

    public init() {}

    public func combo(for action: ShortcutAction) -> KeyCombo? {
        if cleared.contains(action.rawValue) { return nil }
        return overrides[action.rawValue] ?? action.defaultCombo
    }

    public mutating func set(_ combo: KeyCombo, for action: ShortcutAction) throws {
        if action.scope == .global && combo.modifiers.isDisjoint(with: [.command, .option, .control]) {
            throw ShortcutError.needsModifier
        }
        if let other = ShortcutAction.allCases.first(where: { $0 != action && self.combo(for: $0) == combo }) {
            throw ShortcutError.clash(other)
        }
        cleared.remove(action.rawValue)
        overrides[action.rawValue] = combo
    }

    public mutating func clear(_ action: ShortcutAction) {
        cleared.insert(action.rawValue)
        overrides[action.rawValue] = nil
    }

    public mutating func restoreDefaults() {
        overrides = [:]
        cleared = []
    }

    public func action(for combo: KeyCombo, scope: ShortcutAction.Scope) -> ShortcutAction? {
        ShortcutAction.allCases.first { $0.scope == scope && self.combo(for: $0) == combo }
    }

    /// Pairs of actions that share keys. Empty unless saved data was edited by hand.
    public func clashes() -> [(ShortcutAction, ShortcutAction)] {
        let actions = ShortcutAction.allCases
        var found: [(ShortcutAction, ShortcutAction)] = []
        for (i, a) in actions.enumerated() {
            for b in actions[(i + 1)...] where combo(for: a) != nil && combo(for: a) == combo(for: b) {
                found.append((a, b))
            }
        }
        return found
    }
}
