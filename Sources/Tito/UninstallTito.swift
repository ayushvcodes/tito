import AppKit
import SwiftUI

/// Uninstall Tito… in the Tito menu (9 Dec). Dragging Tito to the Bin left its helper running and
/// starting at every login, because the helper is your own background item, not the app's: macOS
/// doesn't let a sandboxed app register one itself. The helper now removes itself when the app is
/// gone (bridge/removal.py); this also moves, if you choose, its working files in ~/.tito to the Bin
/// (never deleted, so they can be put back), which
/// only the helper can reach. Meetings in ~/Documents/Tito are never touched.
struct UninstallButton: View {
    let model: AppModel

    var body: some View {
        Button("Uninstall Tito…") { TitoUninstaller.run(model: model) }
    }
}

@MainActor
enum TitoUninstaller {
    static func run(model: AppModel) {
        let alert = NSAlert()
        alert.messageText = "Uninstall Tito?"
        alert.informativeText = "Tito's helper stops and won't start again. Your meetings in Documents › Tito are kept. "
            + "Afterwards Tito quits, and you drag it from Applications to the Bin."
        let box = NSButton(checkboxWithTitle: "Also move Tito's working files to the Bin: the copies of your repos, the agents' files and logs (the .tito folder in your home folder)",
                           target: nil, action: nil)
        box.state = .off
        alert.accessoryView = box
        alert.addButton(withTitle: "Uninstall")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let removeData = box.state == .on

        guard model.helper.isRunning, let files = model.files, (try? files.uninstall(removeData: removeData)) != nil else {
            finish(helperRemoved: false, removeData: removeData)
            return
        }
        // The helper takes a command within half a second, then removes itself at once.
        Task { @MainActor in
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if files.pendingCommands() == 0 { break }
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            finish(helperRemoved: files.pendingCommands() == 0, removeData: removeData)
        }
    }

    private static func finish(helperRemoved: Bool, removeData: Bool) {
        let done = NSAlert()
        if helperRemoved {
            done.messageText = "Tito's helper is removed"
            if removeData {
                // Moved, not deleted: if the Bin refused, the helper leaves .tito where it is.
                let stillThere = FileManager.default.fileExists(atPath: BridgeFiles.realHome + "/.tito")
                done.informativeText = stillThere
                    ? "Its working files couldn't be moved to the Bin, so they're still in the .tito folder in your home folder. "
                    : "Its working files are in the Bin, as \"Tito working files\", if you want them back. "
            }
        } else {
            done.messageText = "Tito's helper isn't running"
            done.informativeText = removeData
                ? "So Tito couldn't move its working files to the Bin. They're in the .tito folder in your home folder: drag it there yourself if you want them gone. "
                : ""
        }
        done.informativeText += "Last step: drag Tito from Applications to the Bin. Tito quits now."
        done.addButton(withTitle: "Show Tito in Finder")
        done.runModal()
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        NSApp.terminate(nil)
    }
}
