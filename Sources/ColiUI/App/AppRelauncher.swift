import AppKit

/// Reopens ColiUI on another Docker engine: the engine is chosen when the app opens, and every adapter is
/// built on its socket. A detached shell waits for this process to exit, then opens the app again.
enum AppRelauncher {
    @MainActor
    static func relaunch() {
        let bundle = Bundle.main.bundleURL
        // `swift run` has no app bundle; start the executable itself.
        let reopen = bundle.pathExtension == "app"
            ? "/usr/bin/open \(quoted(bundle.path))"
            : quoted(Bundle.main.executablePath ?? CommandLine.arguments[0]) + " >/dev/null 2>&1 &"
        let pid = ProcessInfo.processInfo.processIdentifier
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.1; done; \(reopen)"]
        do {
            try process.run()
        } catch {
            // Without the helper the app would close and stay closed; keep it open on the old engine instead.
            return
        }
        NSApp.terminate(nil)
    }

    private static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
