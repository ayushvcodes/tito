/// The folder Tito's app and its helper share: questions, answers, the helper's settings
/// and log, and the repo index.
///
/// It lives in ~/.tito/shared rather than in the app's own container, because macOS
/// protects an app's container from other programs, and a background helper gets no prompt
/// to ask for access (seen 26 Nov 2026: "Operation not permitted"). The sandboxed app may use
/// it through one entitlement that allows ~/.tito/ and nothing else.
public enum SharedFolder {
    public static func root(home: String) -> String {
        home + "/.tito/shared"
    }
}
