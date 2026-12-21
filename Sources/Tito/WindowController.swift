import AppKit
import Combine
import TitoCore
import SwiftUI

/// Tito's one window, in two sizes.
///
/// Full size: the sidebar and pages. Meeting size: the same window as dark glass, floating above
/// other apps and full-screen calls, sized to its content (compact) or with the transcript
/// (expanded). It replaced a separate overlay panel on 26 Nov: with two windows, a minimised main
/// window was hard to find, because the floating overlay counted as an open window.
///
/// The window itself is SwiftUI's (the "main" scene); WindowAccessor hands it over here, and
/// this controller sets its level, title bar, appearance, screen-share visibility and frame.
@MainActor
final class WindowController: ObservableObject {
    enum Size: Equatable { case full, compact, expanded }

    @Published private(set) var size: Size = .full
    var expanded: Bool { size == .expanded }
    var meeting: Bool { size != .full }

    private(set) weak var window: NSWindow?
    private weak var model: AppModel?
    private var keyMonitor: Any?
    private var watchers: Set<AnyCancellable> = []
    /// The full-size frame to go back to, and the meeting-size top-right corner to reuse.
    private var fullFrame: NSRect?
    private var meetingTopRight: NSPoint? {
        get { (UserDefaults.standard.array(forKey: "meetingTopRight") as? [Double]).flatMap { $0.count == 2 ? NSPoint(x: $0[0], y: $0[1]) : nil } }
        set { UserDefaults.standard.set(newValue.map { [Double($0.x), Double($0.y)] }, forKey: "meetingTopRight") }
    }
    /// What the window looked like before meeting size changed it, to restore exactly.
    private var original: (style: NSWindow.StyleMask, transparent: Bool, title: NSWindow.TitleVisibility)?

    static let compactWidth: CGFloat = 400 * Theme.scale
    static let expandedSize = NSSize(width: 440 * Theme.scale, height: 760 * Theme.scale)
    static let compactHeights: ClosedRange<CGFloat> = (150 * Theme.scale)...(640 * Theme.scale)
    private var compactHeight: CGFloat = 260 * Theme.scale
    private var resizePending = false

    func attach(model: AppModel) {
        self.model = model
        model.settings.$hideFromScreenShare
            .sink { [weak self] hidden in self?.window?.sharingType = hidden ? .none : .readOnly }
            .store(in: &watchers)
    }

    /// Called once SwiftUI has made the window.
    func adopt(_ window: NSWindow) {
        guard self.window !== window, let model else { return }
        self.window = window
        // Closed and opened again (Dock, Open Tito): start at full size.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.size = .full
                self?.fullFrame = nil
            }
        }
        original = (window.styleMask, window.titlebarAppearsTransparent, window.titleVisibility)
        window.sharingType = model.settings.hideFromScreenShare ? .none : .readOnly
        installKeys(model: model, window: window)
        apply(size, animate: false)
    }

    // MARK: - Showing

    /// Full size, in front.
    func showFull() {
        size = .full
        present(activate: true)
    }

    /// Meeting size (compact unless already expanded). `activate` takes keyboard focus, for typing.
    func showMeeting(activate: Bool = false) {
        if size == .full {
            // Note where things are now, before the content changes: SwiftUI shrinks the window
            // to the new content anchored at its top-left, and taking the position after that put
            // meeting size in the top-left corner (26 Nov).
            if let window, window.isVisible, window.level == .normal {
                fullFrame = window.frame
            }
            meetingTarget = meetingTopRight ?? defaultTopRight()
            size = .compact
        }
        present(activate: activate)
    }

    /// Starting a meeting: if you're looking at full size, stay there (the live page shows the
    /// meeting); otherwise show meeting size. Shrinking the window you were using looked like a
    /// crash (26 Nov).
    func showForStart() {
        if let window, window.isVisible, !window.isMiniaturized, window.isKeyWindow, size == .full {
            return
        }
        showMeeting()
    }

    /// For an answer arriving from a shortcut: if Tito is already on screen at either size,
    /// just bring it forward without taking focus; otherwise show it at meeting size.
    func showForAnswer() {
        if let window, window.isVisible, !window.isMiniaturized {
            window.orderFrontRegardless()
        } else {
            showMeeting()
        }
    }

    func toggleSize() {
        meeting ? showFull() : showMeeting(activate: true)
    }

    /// ⌥⌘O: show Tito at meeting size, or hide it if it's in front.
    func toggle() {
        if let window, window.isVisible, !window.isMiniaturized, window.isOnActiveSpace { window.orderOut(nil) } else { showMeeting() }
    }

    func hide() {
        window?.orderOut(nil)
    }

    func setExpanded(_ value: Bool) {
        guard meeting else { return }
        size = value ? .expanded : .compact
        apply(size, animate: true)
    }

    private func present(activate: Bool) {
        guard let window else {
            // Closed: SwiftUI makes it again, and adopt() applies the size.
            model?.openMainWindow()
            return
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        apply(size, animate: false)
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
        }
    }

    // MARK: - Applying a size

    private func apply(_ size: Size, animate: Bool) {
        guard let window else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        switch size {
        case .full:
            if window.level != .normal {
                meetingTopRight = NSPoint(x: window.frame.maxX, y: window.frame.maxY)  // remember where you put it
            }
            window.level = .normal
            window.collectionBehavior = []
            window.appearance = nil
            if let original {
                window.styleMask = original.style
                window.titlebarAppearsTransparent = original.transparent
                window.titleVisibility = original.title
            }
            window.toolbar?.isVisible = true
            if let fullFrame {
                window.setFrame(fullFrame, display: true, animate: animate && !reduceMotion)
            } else if window.frame.width < 700 {
                // Quit at meeting size, macOS restores the window that small: open full size normally.
                let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
                let size = NSSize(width: min(980 * Theme.scale, screen.width), height: min(640 * Theme.scale, screen.height))
                window.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height), display: true)
            }
        case .compact, .expanded:
            if window.level == .normal, fullFrame == nil { fullFrame = window.frame }
            window.level = .floating
            // .managed and .participatesInCycle keep it in the Dock's window list and ⌘`, which a
            // floating all-Spaces window otherwise drops out of (26 Nov: "don't see it in its icon drawer").
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .managed, .participatesInCycle]
            window.isExcludedFromWindowsMenu = false
            window.appearance = nil  // follows Light or Dark in Settings, like full size (30 Nov)
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.toolbar?.isVisible = false
            let height = size == .expanded ? Self.expandedSize.height : compactHeight
            let width = size == .expanded ? Self.expandedSize.width : Self.compactWidth
            window.setFrame(meetingFrame(width: width, height: height, in: window), display: true, animate: animate && !reduceMotion)
        }
    }

    /// Meeting size keeps its top-right corner where you last put it, or sits at the screen's top right.
    /// Where meeting size goes next: set when switching from full size, then follows the window.
    private var meetingTarget: NSPoint?

    private func defaultTopRight() -> NSPoint {
        let screen = (window?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: screen.maxX - 16, y: screen.maxY - 16)
    }

    private func meetingFrame(width: CGFloat, height: CGFloat, in window: NSWindow) -> NSRect {
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let topRight: NSPoint
        if let target = meetingTarget {
            topRight = target  // just switched from full size: where meeting size was last, or top right
            meetingTarget = nil
        } else {
            topRight = NSPoint(x: window.frame.maxX, y: window.frame.maxY)  // already meeting size: stay put
        }
        var frame = NSRect(x: topRight.x - width, y: topRight.y - height, width: width, height: height)
        frame.origin.x = min(max(frame.origin.x, screen.minX), screen.maxX - width)
        frame.origin.y = min(max(frame.origin.y, screen.minY), screen.maxY - height)
        return frame
    }

    /// The compact size is as tall as what it shows. Applied on the next run-loop turn, once per
    /// burst of changes, not from inside SwiftUI's layout pass.
    func fitCompact(height: CGFloat) {
        compactHeight = min(max(height.rounded(), Self.compactHeights.lowerBound), Self.compactHeights.upperBound)
        guard !resizePending else { return }
        resizePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.resizePending = false
            guard self.size == .compact, let window = self.window, abs(window.frame.height - self.compactHeight) > 1 else { return }
            var frame = window.frame
            frame.origin.y += frame.height - self.compactHeight  // keep the top edge where it was
            frame.size = NSSize(width: Self.compactWidth, height: self.compactHeight)
            window.setFrame(frame, display: true, animate: false)
        }
    }

    // MARK: - Keys

    /// In-app keys (arrows, Space, E, C, /, Esc): only while Tito's window is focused and you
    /// aren't typing in a field.
    private func installKeys(model: AppModel, window: NSWindow) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak model, weak window] event in
            guard let model, let window, event.window === window, !(window.firstResponder is NSTextView) else { return event }
            var mods: KeyCombo.Modifiers = []
            if event.modifierFlags.contains(.command) { mods.insert(.command) }
            if event.modifierFlags.contains(.option) { mods.insert(.option) }
            if event.modifierFlags.contains(.control) { mods.insert(.control) }
            if event.modifierFlags.contains(.shift) { mods.insert(.shift) }
            // ⌘A and ⌘C act on transcript lines while a live transcript is on screen: there, a
            // click picks lines for answers, so text can't be drag-selected (30 Nov).
            if mods == [.command], model.ask.transcriptsShown > 0 {
                if event.keyCode == KeyCode.a { model.ask.selectAllLines(); return nil }
                if event.keyCode == KeyCode.c, model.ask.copySelectedLines() { return nil }
            }
            // Delete with lines selected in the live transcript: delete them (the Undo bar brings them back).
            if mods.isEmpty, event.keyCode == 51 || event.keyCode == 117, model.ask.transcriptsShown > 0, !model.ask.selection.isEmpty {
                model.deleteLiveLines(model.ask.selection)
                return nil
            }
            let combo = KeyCombo(keyCode: event.keyCode, modifiers: mods)
            guard let action = model.settings.shortcuts.action(for: combo, scope: .inApp) else { return event }
            model.perform(action)
            return nil
        }
    }
}

/// Hands SwiftUI's window to the WindowController once it exists.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { if let window = view.window { onWindow(window) } }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { if let window = view.window { onWindow(window) } }
    }
}

/// The glass behind meeting size: dark HUD glass in dark mode, light popover glass in light.
struct GlassBackground: NSViewRepresentable {
    let dark: Bool

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = dark ? .hudWindow : .popover
    }
}

/// The window's content: the full app, or the meeting view on dark glass.
struct TitoRootView: View {
    let model: AppModel
    @ObservedObject var window: WindowController
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if window.meeting {
                OverlayView(model: model, overlay: window)
                    .background(GlassBackground(dark: scheme == .dark).ignoresSafeArea())
                    .ignoresSafeArea(.container, edges: .top)
            } else {
                MainView(model: model)
            }
        }
        .background(WindowAccessor { window.adopt($0) })
        .onAppear { AppAppearance.apply(model.settings.appearance) }
    }
}
