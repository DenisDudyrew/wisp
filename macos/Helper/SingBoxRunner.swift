import Foundation
import SystemConfiguration

/// A temporary service belongs to this store session. Closing the session
/// (including helper death) drops only our key, leaving DHCP and manual DNS intact.
final class TunnelDNS {
    static let interface = "utun9"
    static let subnet = "172.19.0.1/30"
    static let settings: [String: Any] = [
        kSCPropNetDNSServerAddresses as String: ["172.19.0.2"],
        kSCPropNetDNSSupplementalMatchDomains as String: [""],
        kSCPropNetDNSSupplementalMatchOrders as String: [1]
    ]

    static func activate(_ process: Process) throws -> AnyObject {
        let deadline = ContinuousClock.now + .seconds(5)
        while process.isRunning && !interfaceReady() && ContinuousClock.now < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard process.isRunning, interfaceReady(),
              let store = SCDynamicStoreCreate(nil, "Wisp tunnel DNS" as CFString, nil, nil),
              SCDynamicStoreAddTemporaryValue(store,
                  "State:/Network/Service/com.denisdudyrew.wisp.tunnel/DNS" as CFString,
                  settings as CFDictionary) else {
            throw SingBoxRunner.HelperError.dnsUnavailable
        }
        return store
    }

    private static func interfaceReady() -> Bool {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return false }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = head
        while let entry = cursor?.pointee {
            cursor = entry.ifa_next
            guard String(cString: entry.ifa_name) == interface,
                  entry.ifa_flags & UInt32(IFF_UP) != 0,
                  let address = entry.ifa_addr, address.pointee.sa_family == AF_INET else { continue }
            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            return ip.s_addr == inet_addr("172.19.0.1")
        }
        return false
    }
}

/// Управление процессом sing-box: запись конфига, запуск/остановка, статус.
/// Выполняется от root внутри launchd daemon'а.
final class SingBoxRunner: NSObject, WispHelperProtocol {
    private let workDir: URL
    private let executableOverride: URL?
    private let activateDNS: (Process) throws -> AnyObject
    private let ownerPID: () -> pid_t?
    private let appURL: URL
    private var ownerExit: DispatchSourceProcess?
    private var appRemoval: DispatchSourceFileSystemObject?
    private var dnsSession: AnyObject?
    private var process: Process?
    private var startedAt: Date?
    private var lastError: String?
    private var apiToken: String?
    private let lock = NSLock()

    init(workDir: URL = URL(fileURLWithPath: "/Library/Application Support/Wisp", isDirectory: true),
         executableOverride: URL? = nil,
         appURL: URL = URL(fileURLWithPath: "/Applications/Wisp.app"),
         ownerPID: @escaping () -> pid_t? = { NSXPCConnection.current()?.processIdentifier },
         activateDNS: @escaping (Process) throws -> AnyObject = TunnelDNS.activate) {
        self.ownerPID = ownerPID
        self.appURL = appURL
        self.activateDNS = activateDNS
        self.workDir = workDir
        self.executableOverride = executableOverride
    }

    /// Путь к бинарнику sing-box: лежит рядом с helper'ом
    /// (Wisp.app/Contents/Library/LaunchServices/).
    ///
    /// argv[0] использовать нельзя: launchd запускает daemon с относительным
    /// BundleProgram ("Contents/Library/..."), и URL(fileURLWithPath:) разворачивает
    /// его от cwd daemon'а ("/"), получается "/Contents/..." — фальшивый путь.
    private var singBoxURL: URL {
        if let executableOverride { return executableOverride }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var size = UInt32(buffer.count)
        _NSGetExecutablePath(&buffer, &size)
        let helperURL = URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath()
        return helperURL.deletingLastPathComponent().appendingPathComponent("sing-box")
    }

    // MARK: - WispHelperProtocol (вызывается по XPC, потоки произвольные)

    func startTunnel(_ rawURIs: [String], selectedRawURI: String, mode: String,
                     directDomains: [String], proxyDomains: [String],
                     routingMode: String, allowLAN: Bool, region: String,
                     withReply reply: @escaping (String?, Date?, String?) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        do {
            let (date, token) = try startLocked(rawURIs: rawURIs, selectedRawURI: selectedRawURI,
                                                mode: mode, directDomains: directDomains,
                                                proxyDomains: proxyDomains, routingMode: routingMode,
                                                allowLAN: allowLAN, region: region)
            reply(nil, date, token)
        } catch {
            lastError = error.localizedDescription
            // Parsing failures can be caused by credential-bearing profile URIs.
            // Keep the private diagnostic log free of user-supplied values.
            HelperLog.write("start request rejected")
            reply(error.localizedDescription, nil, nil)
        }
    }

    func stopTunnel(withReply reply: @escaping (String?) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        do {
            try stopLocked()
            lastError = nil
            reply(nil)
        } catch {
            reply(error.localizedDescription)
        }
    }

    func status(withReply reply: @escaping (NSDictionary) -> Void) {
        lock.lock()
        if let process, !process.isRunning { finishLocked(process) }
        var dict: [String: Any] = [
            "running": process != nil,
        ]
        if let startedAt { dict["startedAt"] = startedAt }
        if let apiToken { dict["apiToken"] = apiToken }
        if let lastError { dict["lastError"] = lastError }
        lock.unlock()
        reply(dict as NSDictionary)
    }

    // MARK: - internals

    private func startLocked(rawURIs: [String], selectedRawURI: String, mode: String,
                             directDomains: [String], proxyDomains: [String],
                             routingMode: String, allowLAN: Bool, region: String) throws -> (Date, String) {
        guard routingMode.utf8.count <= 16, region.utf8.count <= 1_048_576 else {
            throw HelperError.invalidConfig
        }
        // The helper validates the XPC caller. Each RPC uses a separate connection.
        guard let pid = ownerPID(), pid > 0 else { throw HelperError.invalidConfig }
        if let process, process.isRunning, let startedAt {
            guard let apiToken else { throw HelperError.invalidConfig }
            return (startedAt, apiToken) // уже запущен — идемпотентно
        }
        try stopLocked()
        try validateInputs(rawURIs: rawURIs, selectedRawURI: selectedRawURI, mode: mode,
                           directDomains: directDomains, proxyDomains: proxyDomains)
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let configJSON: String
        do {
            let policy = RoutingPolicy(mode: routingMode, allowLan: allowLAN, directDomains: directDomains,
                                       proxyDomains: proxyDomains, region: region)
            configJSON = try routedConfig(rawUris: rawURIs, selectedRawUri: selectedRawURI,
                                          mode: mode == "manual" ? mode : "ranked",
                                          policy: policy, tunName: TunnelDNS.interface)
        } catch WispError.UnsupportedTransport {
            throw HelperError.unsupportedTransport
        }
        let configJSONWithToken = try addAPIToken(token, to: configJSON)
        try validateConfig(configJSONWithToken)

        let singBox = singBoxURL
        guard FileManager.default.isExecutableFile(atPath: singBox.path) else {
            throw HelperError.singBoxMissing(singBox.path)
        }

        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: workDir.path)
        let configURL = workDir.appendingPathComponent("active-config.json")
        do {
            try configJSONWithToken.write(to: configURL, atomically: true, encoding: .utf8)
            // В конфиге — секреты (uuid/пароли): читаем только root.
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)

            let logURL = workDir.appendingPathComponent("sing-box.log")
            // Keep diagnostics bounded and private. Logs can contain remote endpoint details.
            if (try? FileManager.default.attributesOfItem(atPath: logURL.path)[.size] as? NSNumber)?.intValue ?? 0 > 1_048_576 {
                try? Data().write(to: logURL, options: .atomic)
            }
            if !FileManager.default.fileExists(atPath: logURL.path) {
                FileManager.default.createFile(atPath: logURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: logURL.path)
            let logHandle = try FileHandle(forWritingTo: logURL)
            logHandle.seekToEndOfFile()

            let process = Process()
            process.executableURL = singBox
            process.arguments = ["run", "-c", configURL.path]
            process.standardOutput = logHandle
            process.standardError = logHandle
            process.terminationHandler = { [weak self] proc in
                guard let self else { return }
                self.lock.withLock { self.finishLocked(proc) }
            }
            try process.run()

            self.process = process
            do {
                try monitorOwner(pid, of: process)
                dnsSession = try activateDNS(process)
            } catch {
                try stopLocked()
                throw error
            }
            let now = Date()
            startedAt = now
            apiToken = token
            lastError = nil
            HelperLog.write("sing-box запущен (pid \(process.processIdentifier))")
            return (now, token)
        } catch {
            // A failed launch must not leave the installer's active-tunnel guard behind.
            if process == nil { try? FileManager.default.removeItem(at: configURL) }
            throw error
        }
    }

    private func validateInputs(rawURIs: [String], selectedRawURI: String, mode: String,
                                directDomains: [String], proxyDomains: [String]) throws {
        let allowedModes: Set<String> = ["auto", "speed", "stability", "manual"]
        guard !rawURIs.isEmpty, rawURIs.count <= 512,
              rawURIs.contains(selectedRawURI), allowedModes.contains(mode),
              directDomains.count <= 10_000, proxyDomains.count <= 10_000,
              directDomains.allSatisfy({ $0.utf8.count <= 253 }),
              proxyDomains.allSatisfy({ $0.utf8.count <= 253 }) else {
            throw HelperError.invalidConfig
        }
        let maximumPayloadSize = 4 * 1024 * 1024
        var payloadSize = 0
        for value in rawURIs {
            let byteCount = value.utf8.count
            guard byteCount <= maximumPayloadSize - payloadSize else {
                throw HelperError.invalidConfig
            }
            payloadSize += byteCount
        }
        for value in directDomains {
            let byteCount = value.utf8.count
            guard byteCount <= maximumPayloadSize - payloadSize else {
                throw HelperError.invalidConfig
            }
            payloadSize += byteCount
        }
        for value in proxyDomains {
            let byteCount = value.utf8.count
            guard byteCount <= maximumPayloadSize - payloadSize else {
                throw HelperError.invalidConfig
            }
            payloadSize += byteCount
        }
    }

    private func addAPIToken(_ token: String, to json: String) throws -> String {
        guard var root = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              var experimental = root["experimental"] as? [String: Any],
              var clash = experimental["clash_api"] as? [String: Any] else {
            throw HelperError.invalidConfig
        }
        clash["secret"] = token
        experimental["clash_api"] = clash
        root["experimental"] = experimental
        let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        guard let result = String(data: data, encoding: .utf8) else { throw HelperError.invalidConfig }
        return result
    }

    private func validateConfig(_ json: String) throws {
        guard json.utf8.count <= 2 * 1024 * 1024,
              let root = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let inbounds = root["inbounds"] as? [[String: Any]], inbounds.count == 1,
              let inbound = inbounds.first, inbound["type"] as? String == "tun",
              inbound["interface_name"] as? String == TunnelDNS.interface,
              (inbound["address"] as? [String])?.first == TunnelDNS.subnet,
              let outbounds = root["outbounds"] as? [[String: Any]], !outbounds.isEmpty else {
            throw HelperError.invalidConfig
        }
        let allowedTypes: Set<String> = [
            "vless", "vmess", "shadowsocks", "trojan", "hysteria2", "tuic",
            "socks", "http", "anytls", "naive", "selector", "direct", "block"
        ]
        var tags = Set<String>()
        for outbound in outbounds {
            guard let tag = outbound["tag"] as? String, !tag.isEmpty, tags.insert(tag).inserted,
                  let type = outbound["type"] as? String, allowedTypes.contains(type) else {
                throw HelperError.invalidConfig
            }
        }
        // WireGuard в sing-box 1.14 — endpoint. Разрешаем только его и только
        // с уникальным тегом; route.final может ссылаться на такой endpoint.
        let endpoints = root["endpoints"] as? [[String: Any]] ?? []
        for endpoint in endpoints {
            guard let tag = endpoint["tag"] as? String, !tag.isEmpty, tags.insert(tag).inserted,
                  endpoint["type"] as? String == "wireguard" else {
                throw HelperError.invalidConfig
            }
        }
        guard let route = root["route"] as? [String: Any],
              let finalTag = route["final"] as? String, tags.contains(finalTag),
              let experimental = root["experimental"] as? [String: Any],
              let clash = experimental["clash_api"] as? [String: Any],
              clash["external_controller"] as? String == "127.0.0.1:19090",
              let secret = clash["secret"] as? String, secret.count == 32 else {
            throw HelperError.invalidConfig
        }
    }

    private func monitorOwner(_ pid: pid_t, of child: Process) throws {
        let fd = open(appURL.path, O_EVTONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw HelperError.invalidConfig }
        let queue = DispatchQueue.global(qos: .utility)
        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        let removal = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.rename, .delete, .revoke], queue: queue)
        let stop = { [weak self, weak child] in
            guard let self, let child else { return }
            self.lock.withLock {
                // A delayed event from a previous connection must not stop a new one.
                guard self.process === child else { return }
                do {
                    try self.stopLocked()
                } catch {
                    HelperLog.write("Не удалось остановить туннель после выхода Wisp")
                }
            }
        }
        exit.setEventHandler(handler: stop)
        removal.setEventHandler(handler: stop)
        removal.setCancelHandler { close(fd) }
        // Cover exit or removal during startup, before the kernel registered the events.
        exit.setRegistrationHandler { if kill(pid, 0) != 0 && errno == ESRCH { stop() } }
        let path = appURL.path
        removal.setRegistrationHandler {
            var original = stat(), installed = stat()
            if fstat(fd, &original) != 0 || lstat(path, &installed) != 0 ||
                original.st_dev != installed.st_dev || original.st_ino != installed.st_ino { stop() }
        }
        ownerExit = exit
        appRemoval = removal
        exit.resume()
        removal.resume()
    }

    private func finishLocked(_ exited: Process) {
        guard process === exited else { return }
        if exited.terminationReason != .exit || exited.terminationStatus != 0 {
            lastError = "sing-box завершился с кодом \(exited.terminationStatus)"
        }
        clearTunnelLocked()
        HelperLog.write("sing-box завершился: код \(exited.terminationStatus)")
    }

    // launchd can kill the helper while leaving its root child reparented to PID 1.
    private func stopOrphanedTunnel() throws {
        guard executableOverride == nil else { return }
        let expected = "/Applications/Wisp.app/Contents/Library/LaunchServices/sing-box"
        guard singBoxURL.path == expected else { return }
        let capacity = Int(proc_listallpids(nil, 0)) + 256
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0, count < capacity else { throw HelperError.stopTimedOut }

        func isOrphan(_ pid: pid_t) -> Bool {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
                  info.pbi_ppid == 1, info.pbi_uid == 0 else { return false }
            var path = [CChar](repeating: 0, count: 4096)
            return proc_pidpath(pid, &path, 4096) > 0 && String(cString: path) == expected
        }

        for pid in pids.prefix(Int(count)) where isOrphan(pid) {
            HelperLog.write("Остановка оставшегося sing-box (pid \(pid))")
            guard kill(pid, SIGTERM) == 0 || errno == ESRCH else { throw HelperError.stopTimedOut }
            for _ in 0..<100 {
                if !isOrphan(pid) { break }
                Thread.sleep(forTimeInterval: 0.05)
            }
            guard !isOrphan(pid) else { throw HelperError.stopTimedOut }
        }
    }

    private func stopLocked() throws {
        if process == nil { try stopOrphanedTunnel() }
        if let process, process.isRunning {
            // SIGTERM lets sing-box remove the TUN routes before a new start.
            process.terminate()
            waitForExit(process, timeout: .seconds(5))
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                HelperLog.write("sing-box не вышел по SIGTERM за 5с — SIGKILL (маршруты могли остаться)")
                waitForExit(process, timeout: .seconds(2))
                guard !process.isRunning else { throw HelperError.stopTimedOut }
            }
        }
        clearTunnelLocked()
    }

    private func waitForExit(_ process: Process, timeout: Duration) {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while process.isRunning, clock.now < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    private func clearTunnelLocked() {
        ownerExit?.cancel()
        ownerExit = nil
        appRemoval?.cancel()
        appRemoval = nil
        dnsSession = nil
        process = nil
        startedAt = nil
        apiToken = nil
        try? FileManager.default.removeItem(at: workDir.appendingPathComponent("active-config.json"))
    }

    enum HelperError: LocalizedError {
        case singBoxMissing(String)
        case dnsUnavailable
        case invalidConfig
        case unsupportedTransport
        case stopTimedOut

        var errorDescription: String? {
            switch self {
            case .singBoxMissing(let path):
                "Не найден исполняемый sing-box по пути \(path) — переустанови Wisp"
            case .dnsUnavailable:
                "Не удалось настроить DNS туннеля. Проверь запуск sing-box и повтори подключение."
            case .invalidConfig:
                "Helper отклонил конфигурацию: проверка безопасности не пройдена"
            case .unsupportedTransport:
                "Wisp не поддерживает транспорт этой точки. Выбери другую."
            case .stopTimedOut:
                "sing-box ещё работает. Повтори отключение."
            }
        }
    }
}
