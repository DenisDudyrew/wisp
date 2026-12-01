import Foundation

/// Управление процессом sing-box: запись конфига, запуск/остановка, статус.
/// Выполняется от root внутри launchd daemon'а.
final class SingBoxRunner: NSObject, WispHelperProtocol {
    private let workDir = URL(fileURLWithPath: "/Library/Application Support/Wisp", isDirectory: true)
    private var process: Process?
    private var startedAt: Date?
    private var lastError: String?
    private let lock = NSLock()

    /// Путь к бинарнику sing-box: лежит рядом с helper'ом
    /// (Wisp.app/Contents/Library/LaunchServices/).
    ///
    /// argv[0] использовать нельзя: launchd запускает daemon с относительным
    /// BundleProgram ("Contents/Library/..."), и URL(fileURLWithPath:) разворачивает
    /// его от cwd daemon'а ("/"), получается "/Contents/..." — фальшивый путь.
    private var singBoxURL: URL {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var size = UInt32(buffer.count)
        _NSGetExecutablePath(&buffer, &size)
        let helperURL = URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath()
        return helperURL.deletingLastPathComponent().appendingPathComponent("sing-box")
    }

    // MARK: - WispHelperProtocol (вызывается по XPC, потоки произвольные)

    func startTunnel(_ configJSON: String, withReply reply: @escaping (String?, Date?) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        do {
            let date = try startLocked(configJSON: configJSON)
            reply(nil, date)
        } catch {
            lastError = error.localizedDescription
            HelperLog.write("start: \(error.localizedDescription)")
            reply(error.localizedDescription, nil)
        }
    }

    func stopTunnel(withReply reply: @escaping (String?) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        stopLocked()
        reply(nil)
    }

    func status(withReply reply: @escaping (NSDictionary) -> Void) {
        lock.lock()
        let running = process?.isRunning ?? false
        if !running { process = nil }
        let dict: [String: Any] = [
            "running": running,
            "startedAt": startedAt as Any,
            "lastError": lastError as Any,
        ]
        lock.unlock()
        reply(dict as NSDictionary)
    }

    // MARK: - internals

    private func startLocked(configJSON: String) throws -> Date {
        if let process, process.isRunning, let startedAt {
            return startedAt // уже запущен — идемпотентно
        }
        stopLocked()

        let singBox = singBoxURL
        guard FileManager.default.isExecutableFile(atPath: singBox.path) else {
            throw HelperError.singBoxMissing(singBox.path)
        }

        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        let configURL = workDir.appendingPathComponent("active-config.json")
        try configJSON.write(to: configURL, atomically: true, encoding: .utf8)
        // В конфиге — секреты (uuid/пароли): читаем только root.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)

        let logURL = workDir.appendingPathComponent("sing-box.log")
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        let logHandle = try FileHandle(forWritingTo: logURL)
        logHandle.seekToEndOfFile()

        let process = Process()
        process.executableURL = singBox
        process.arguments = ["run", "-c", configURL.path]
        process.standardOutput = logHandle
        process.standardError = logHandle
        process.terminationHandler = { [weak self] proc in
            self?.lock.lock()
            if proc.terminationReason != .exit || proc.terminationStatus != 0 {
                self?.lastError = "sing-box завершился с кодом \(proc.terminationStatus)"
            }
            self?.startedAt = nil
            self?.process = nil
            self?.lock.unlock()
            HelperLog.write("sing-box завершился: код \(proc.terminationStatus)")
        }
        try process.run()

        self.process = process
        let now = Date()
        startedAt = now
        lastError = nil
        HelperLog.write("sing-box запущен (pid \(process.processIdentifier))")
        return now
    }

    private func stopLocked() {
        guard let process, process.isRunning else {
            self.process = nil
            return
        }
        // SIGTERM: sing-box корректно снимает auto_route/strict_route маршруты и utun.
        process.terminate()
        let deadline = Date().addingTimeInterval(5)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            HelperLog.write("sing-box не вышел по SIGTERM за 5с — SIGKILL (маршруты могли остаться)")
        }
        self.process = nil
        startedAt = nil
    }

    enum HelperError: LocalizedError {
        case singBoxMissing(String)

        var errorDescription: String? {
            switch self {
            case .singBoxMissing(let path):
                "Не найден исполняемый sing-box по пути \(path) — переустанови Wisp"
            }
        }
    }
}
