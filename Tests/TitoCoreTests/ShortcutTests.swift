import Foundation
@testable import TitoCore

private let suite = "Shortcuts"

let shortcutTests: [TestCase] = [
    TestCase(suite, "defaults match the plan and read the way macOS menus show them") {
        let set = ShortcutSet()
        expect(set.combo(for: .explainRecent)?.display == "⌥⌘E", set.combo(for: .explainRecent)?.display ?? "nil")
        expect(set.combo(for: .checkRecent)?.display == "⌥⌘K")
        expect(set.combo(for: .toggleListening)?.display == "⌥⌘L")
        expect(set.combo(for: .copyAnswer)?.display == "⇧⌘C")
        expect(set.combo(for: .moveUp)?.display == "↑")
        expect(set.combo(for: .toggleLine)?.display == "Space")
        expect(set.combo(for: .askSelection)?.display == "/")
    },

    TestCase(suite, "no two default actions share keys") {
        expect(ShortcutSet().clashes().isEmpty, "\(ShortcutSet().clashes())")
    },

    TestCase(suite, "setting keys another action already uses is refused, naming that action") {
        var set = ShortcutSet()
        do {
            try set.set(KeyCombo(keyCode: KeyCode.e, modifiers: [.option, .command]), for: .checkRecent)
            expect(false, "a clash was accepted")
        } catch let ShortcutError.clash(other) {
            expect(other == .explainRecent)
        }
        expect(set.combo(for: .checkRecent)?.display == "⌥⌘K", "the old keys were lost")
    },

    TestCase(suite, "a global shortcut needs ⌘, ⌥ or ⌃, or it would fire while typing anywhere") {
        var set = ShortcutSet()
        do {
            try set.set(KeyCombo(keyCode: KeyCode.e, modifiers: [.shift]), for: .explainRecent)
            expect(false, "a global shortcut without a modifier was accepted")
        } catch ShortcutError.needsModifier {}
        // In-app keys may be single keys.
        try set.set(KeyCombo(keyCode: KeyCode.x, modifiers: []), for: .explainSelection)
        expect(set.combo(for: .explainSelection)?.display == "X")
    },

    TestCase(suite, "a cleared shortcut stays off, and restore brings back the default") {
        var set = ShortcutSet()
        set.clear(.toggleOverlay)
        expect(set.combo(for: .toggleOverlay) == nil)
        set.restoreDefaults()
        expect(set.combo(for: .toggleOverlay)?.display == "⌥⌘O")
    },

    TestCase(suite, "a key press finds its action, only within the right scope") {
        let set = ShortcutSet()
        expect(set.action(for: KeyCombo(keyCode: KeyCode.e, modifiers: []), scope: .inApp) == .explainSelection)
        expect(set.action(for: KeyCombo(keyCode: KeyCode.e, modifiers: [.option, .command]), scope: .global) == .explainRecent)
        expect(set.action(for: KeyCombo(keyCode: KeyCode.e, modifiers: []), scope: .global) == nil)
    },

    TestCase(suite, "changes survive saving and loading, and actions added later get their defaults") {
        var set = ShortcutSet()
        try set.set(KeyCombo(keyCode: KeyCode.j, modifiers: [.control, .option]), for: .explainRecent)
        set.clear(.toggleOverlay)
        let data = try JSONEncoder().encode(set)
        let back = try JSONDecoder().decode(ShortcutSet.self, from: data)
        expect(back.combo(for: .explainRecent)?.display == "⌃⌥J")
        expect(back.combo(for: .toggleOverlay) == nil)
        expect(back.combo(for: .checkRecent)?.display == "⌥⌘K")
    },
]
