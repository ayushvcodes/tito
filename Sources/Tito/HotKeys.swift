import Carbon.HIToolbox
import TitoCore
import Foundation

/// Global shortcuts, registered with macOS's hot-key service. Unlike keyboard monitoring,
/// this needs no Accessibility or Input Monitoring permission.
///
/// macOS doesn't refuse keys another app also registered (tested 5 Dec: two apps both got
/// ⌥⌘E), so a clash with another app can't be detected here. It refuses only rarely, e.g. the
/// same keys twice within Tito; `refused` lists those actions.
@MainActor
final class HotKeys {
    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: ShortcutAction] = [:]
    private var handler: EventHandlerRef?
    private var onPress: ((ShortcutAction) -> Void)?
    private static let signature: OSType = 0x4359_524E // "CYRN"

    /// Global actions macOS didn't accept.
    private(set) var refused: Set<ShortcutAction> = []

    func install(_ set: ShortcutSet, onPress: @escaping (ShortcutAction) -> Void) {
        self.onPress = onPress
        installHandlerIfNeeded()
        unregisterAll()
        for (index, action) in ShortcutAction.allCases.enumerated() where action.scope == .global {
            guard let combo = set.combo(for: action) else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(index))
            let status = RegisterEventHotKey(UInt32(combo.keyCode), Self.carbonModifiers(combo.modifiers), id,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
                actions[UInt32(index)] = action
            } else {
                refused.insert(action)
            }
        }
    }

    private func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        actions = [:]
        refused = []
    }

    fileprivate func fire(_ id: UInt32) {
        if let action = actions[id] { onPress?(action) }
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, user in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            if let user {
                let hotKeys = Unmanaged<HotKeys>.fromOpaque(user).takeUnretainedValue()
                let hotKeyID = id.id
                DispatchQueue.main.async { MainActor.assumeIsolated { hotKeys.fire(hotKeyID) } }
            }
            return noErr
        }, 1, &spec, me, &handler)
    }

    static func carbonModifiers(_ m: KeyCombo.Modifiers) -> UInt32 {
        var value: UInt32 = 0
        if m.contains(.command) { value |= UInt32(cmdKey) }
        if m.contains(.option) { value |= UInt32(optionKey) }
        if m.contains(.control) { value |= UInt32(controlKey) }
        if m.contains(.shift) { value |= UInt32(shiftKey) }
        return value
    }
}
