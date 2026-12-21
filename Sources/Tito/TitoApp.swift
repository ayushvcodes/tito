import TitoCore
import SwiftUI

struct TitoApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        // Tito's one window: full size or meeting size (see WindowController).
        Window("Tito", id: "main") {
            TitoRootView(model: model, window: model.window)
        }
        .defaultSize(width: 980 * Theme.scale, height: 640 * Theme.scale)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .help) { SetupAgainButton() }
            CommandGroup(before: .appTermination) { UninstallButton(model: model) }
        }

        Window("Set up Tito", id: "setup") {
            SetupWizardView(model: model)
        }
        .windowResizability(.contentSize)

        MenuBarExtra {
            MenuBarView(model: model)
        } label: {
            MenuBarLabel(session: model.session)
        }

        Settings {
            SettingsView(model: model)
        }
    }
}

/// The menu bar icon. It's always there, so it also opens the main window when the overlay
/// asks for it ("Open Tito").
private struct MenuBarLabel: View {
    /// Not observed: the session publishes on every transcript word, and the menu bar icon only
    /// needs to know whether it's listening.
    let session: SessionController
    @State private var listening = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // The app icon's owl; its rings fill in while listening (MenuBarIcon).
        Image(nsImage: listening ? MenuBarIcon.listening : MenuBarIcon.idle)
            .accessibilityLabel(listening ? "Tito, listening" : "Tito")
            .onReceive(session.$state.removeDuplicates()) { listening = $0 == .listening }
            .onReceive(NotificationCenter.default.publisher(for: .titoOpenMain)) { _ in openWindow(id: "main") }
    }
}

/// Opens setup from the start, in the menu bar menu and the Help menu (7 Dec). Setup only opened
/// by itself on a first run, and Tito remembers that in its own settings, which macOS keeps when
/// the app is deleted: a reinstall went straight to the main window, and nothing reopened setup.
/// Nothing is reset: setup changes only what you change in it.
struct SetupAgainButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Set up Tito again…") {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "setup")
        }
    }
}

/// The menu bar menu: listening, the overlay, quick questions, answers on or off.
struct MenuBarView: View {
    let model: AppModel
    @ObservedObject var session: SessionController
    @ObservedObject var helper: HelperManager
    @ObservedObject var settings: AppSettings
    @ObservedObject var window: WindowController

    init(model: AppModel) {
        self.model = model
        session = model.session
        helper = model.helper
        settings = model.settings
        window = model.window
    }

    var body: some View {
        Text(statusLine)
        Text(helper.summary.headline)
        Divider()
        Button(session.state == .listening ? "Stop listening" : "Start listening") { model.toggleListening() }
            .keyboardShortcut(for: settings.shortcuts.combo(for: .toggleListening))
        Button(window.meeting ? "Full size" : "Meeting size") { window.toggleSize() }
        Button("Show or hide Tito") { window.toggle() }
            .keyboardShortcut(for: settings.shortcuts.combo(for: .toggleOverlay))
        Divider()
        Button(ShortcutAction.explainRecent.title(quickWindow: settings.quickWindow)) { model.perform(.explainRecent) }
            .keyboardShortcut(for: settings.shortcuts.combo(for: .explainRecent))
        Button(ShortcutAction.checkRecent.title(quickWindow: settings.quickWindow)) { model.perform(.checkRecent) }
            .keyboardShortcut(for: settings.shortcuts.combo(for: .checkRecent))
        Button(ShortcutAction.askRecent.title(quickWindow: settings.quickWindow) + "…") { model.perform(.askRecent) }
            .keyboardShortcut(for: settings.shortcuts.combo(for: .askRecent))
        Divider()
        if helper.isRunning {
            Button("Turn off answers") { helper.turnOff() }
        } else if let action = helper.summary.action {
            Button(action.label) { helper.perform(action) }
        }
        Divider()
        Button("Open Tito") { window.showFull() }
        SetupAgainButton()
        SettingsLink { Text("Settings…") }
        Button("Quit Tito") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusLine: String {
        switch session.state {
        case .listening: "Listening for \(TimeText.clock(session.elapsed()))"
        case .preparing(let message): message
        case .stopping: "Saving the meeting…"
        case .failed(let message): message
        case .idle: "Not listening"
        }
    }
}

extension View {
    /// Shows a Tito shortcut next to a menu item. The key itself is handled by the
    /// global hot key, so this is only the label macOS draws.
    @ViewBuilder func keyboardShortcut(for combo: KeyCombo?) -> some View {
        if let combo, let key = combo.keyEquivalent {
            keyboardShortcut(key, modifiers: combo.eventModifiers)
        } else {
            self
        }
    }
}

extension KeyCombo {
    var keyEquivalent: KeyEquivalent? {
        switch keyCode {
        case KeyCode.up: return .upArrow
        case KeyCode.down: return .downArrow
        case KeyCode.left: return .leftArrow
        case KeyCode.right: return .rightArrow
        case KeyCode.space: return .space
        case KeyCode.escape: return .escape
        case KeyCode.returnKey: return .return
        case KeyCode.tab: return .tab
        default:
            let name = display.drop { "⌃⌥⇧⌘".contains($0) }
            guard name.count == 1, let c = name.lowercased().first else { return nil }
            return KeyEquivalent(c)
        }
    }

    var eventModifiers: EventModifiers {
        var m: EventModifiers = []
        if modifiers.contains(.command) { m.insert(.command) }
        if modifiers.contains(.option) { m.insert(.option) }
        if modifiers.contains(.control) { m.insert(.control) }
        if modifiers.contains(.shift) { m.insert(.shift) }
        return m
    }
}
