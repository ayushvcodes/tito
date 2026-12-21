import Foundation

// Tito Helper: what macOS starts for Tito's background helper (7 Dec). It sets up the helper's
// PATH as run.sh does and runs the Python helper (Contents/Resources/bridge/tito_bridge.py)
// underneath it.
//
// Why a program of its own instead of `bash run.sh`: macOS decides "may this read Documents?"
// per program. For bash running python it refused silently, with no question asked, so a repos
// folder in Documents could never be read in the background. For a signed program inside Tito.app
// it asks, naming the app ("Tito would like to access files in your Documents folder"; seen 7 Dec,
// macOS recorded Tito, dev.ayvy.Tito, with Tito Helper as the program asking), and the answer
// covers the Python started underneath it, and nothing else on the Mac. Tested 7 Dec: after Allow,
// the helper read a repos folder in Documents it had been refused until then.

// `TitoHelper --trash <path>`: moves one file or folder to the Bin with macOS's own call, for
// Uninstall Tito…'s "also move working files to the Bin" (bridge/removal.py; Python has no way to
// do it). Nothing is ever deleted; a link is moved itself, not what it points to (9 Dec).
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--trash" {
    var moved: NSURL?
    do {
        try FileManager.default.trashItem(at: URL(fileURLWithPath: CommandLine.arguments[2]), resultingItemURL: &moved)
        print(moved?.path ?? "moved to the Bin")
        exit(0)
    } catch {
        FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
        exit(1)
    }
}

let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
let app = executable.resolvingSymlinksInPath()
    .deletingLastPathComponent()  // MacOS
    .deletingLastPathComponent()  // Contents
    .deletingLastPathComponent()  // Tito.app
let bridge = app.appendingPathComponent("Contents/Resources/bridge", isDirectory: true)

var environment = ProcessInfo.processInfo.environment
let home = environment["HOME"] ?? NSHomeDirectory()
// Background items start with a bare PATH. tito-git (in the bridge folder) comes first: it is the
// only command the agent may run. Then where claude, gh and git live.
environment["PATH"] = [bridge.path, "\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
                       environment["PATH"] ?? ""].filter { !$0.isEmpty }.joined(separator: ":")

let python = Process()
python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
python.arguments = ["-u", "tito_bridge.py"]
python.currentDirectoryURL = bridge
// Python stops when Tito Helper is gone (it checks this is still its parent): if Tito Helper is
// killed outright, for example when an update replaces it, Python would otherwise run on alone,
// hold the helper's lock, and make the restarted one step aside (seen 7 Dec).
environment["TITO_HELPER_PARENT"] = String(getpid())
python.environment = environment

// launchd stops the helper with SIGTERM: pass it on, so Python ends cleanly.
var sources: [DispatchSourceSignal] = []
for sig in [SIGTERM, SIGINT, SIGHUP] {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    source.setEventHandler { if python.isRunning { kill(python.processIdentifier, sig) } }
    source.resume()
    sources.append(source)
}

python.terminationHandler = { process in exit(process.terminationStatus) }
do {
    try python.run()
} catch {
    FileHandle.standardError.write("Tito Helper couldn't start Python: \(error.localizedDescription)\n".data(using: .utf8)!)
    exit(1)
}
dispatchMain()
