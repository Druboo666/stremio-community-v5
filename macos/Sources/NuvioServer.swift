import Foundation

/// Runs the Nuvio add-on server (Resources/nuvio/server.js) with the bundled Node runtime.
/// Off until the user turns it on. Use it on the main thread.
final class NuvioServer {
    static let port = 11491
    private let folder = MyStremio.data.appendingPathComponent("nuvio", isDirectory: true)
    private var switchFile: URL { folder.appendingPathComponent("enabled") }
    private var process: Process?
    private var stopping = false
    private var restarts = 0

    var isEnabled: Bool { FileManager.default.fileExists(atPath: switchFile.path) }

    /// The key keeps other websites and programs out. It is made once, because the add-on's address contains it.
    private func key() -> String? {
        let url = folder.appendingPathComponent("key")
        if let saved = try? String(contentsOf: url, encoding: .utf8), saved.count == 48, saved.allSatisfy(\.isHexDigit) { return saved }
        var bytes = [UInt8](repeating: 0, count: 24)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        let new = bytes.map { String(format: "%02x", $0) }.joined()
        try? FileManager.default.removeItem(at: url)
        return FileManager.default.createFile(atPath: url.path, contents: Data(new.utf8), attributes: [.posixPermissions: 0o600]) ? new : nil
    }

    func status() -> [String: Any] {
        guard isEnabled, process?.isRunning == true, let key = key() else { return ["enabled": isEnabled, "url": NSNull()] }
        return ["enabled": true, "url": "http://127.0.0.1:\(Self.port)/\(key)/"]
    }

    func setEnabled(_ on: Bool) {
        if on {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            FileManager.default.createFile(atPath: switchFile.path, contents: nil)
            restarts = 0
            startIfEnabled()
        } else {
            try? FileManager.default.removeItem(at: switchFile)
            stop()
        }
    }

    func startIfEnabled() {
        guard isEnabled, process == nil, let key = key() else { return }
        let res = Paths.resources, p = Process()
        p.executableURL = res.appendingPathComponent("node")
        p.arguments = ["-r", res.appendingPathComponent("shell-watchdog.js").path, res.appendingPathComponent("nuvio/server.js").path]
        // Only what it needs: the app's own environment stays out of reach.
        p.environment = [
            "NUVIO_PORT": String(Self.port), "NUVIO_KEY": key, "NUVIO_CONFIG": folder.appendingPathComponent("plugins.json").path,
            "NUVIO_APP_ORIGIN": "http://127.0.0.1:\(WebUIServer.port)", "STREMIO_SHELL_PID": String(getpid()),
            "NUVIO_DEBUG": AppInfo.debug ? "1" : "",
        ]
        let log = folder.appendingPathComponent("nuvio.log")
        FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600])
        if let out = try? FileHandle(forWritingTo: log) {
            p.standardOutput = out
            p.standardError = out
        }
        p.terminationHandler = { [weak self] ended in DispatchQueue.main.async { self?.exited(ended) } }
        do { try p.run() } catch {
            Log.error("[NUVIO]: Failed to start: \(error.localizedDescription)")
            return
        }
        stopping = false
        process = p
        Log.info("[NUVIO]: Started (pid \(p.processIdentifier))")
    }

    private func exited(_ ended: Process) {
        guard ended === process else { return }
        process = nil
        guard !stopping, isEnabled else { return }
        Log.error("[NUVIO]: Exited with status \(ended.terminationStatus), see nuvio.log")
        guard restarts < 3 else { return }
        restarts += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.startIfEnabled() }
    }

    func stop() {
        stopping = true
        process?.terminate()
        process = nil
    }
}
