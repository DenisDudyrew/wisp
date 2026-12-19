import Foundation
import Darwin

/// Fetches subscription data without allowing a second DNS lookup to change the
/// destination after public-address validation. curl's --resolve pins each
/// HTTPS request to the address we validated while retaining hostname-based TLS.
enum SubscriptionFetcher {
    enum FetchError: Error {
        case invalidURL
        case unsafeAddress
        case resolutionFailed
        case transferFailed
        case tooLarge
        case badResponse
        case redirectRejected
    }

    struct Result {
        let data: Data
        let finalURL: URL
        /// Метаданные провайдера из HTTP-заголовков подписки (как в Happ/Streisand):
        /// profile-title, subscription-userinfo, profile-update-interval, announce.
        let provider: ProviderInfo?
        var alternatives: [Data] = []
    }

    /// Информация о провайдере, которую панели подписок отдают заголовками.
    struct ProviderInfo: Equatable {
        var title: String?
        var updateIntervalHours: Int?
        var uploadBytes: UInt64?
        var downloadBytes: UInt64?
        var totalBytes: UInt64?
        var expiresAt: Date?
        var announce: String?
        var supportURL: String?
    }

    private struct CurlResult: Sendable {
        let statusCode: Int
        let redirectURL: String?
        let userinfo: String?
        let title: String?
        let updateInterval: String?
        let announce: String?
        let supportURL: String?
    }

    private static let maximumRedirects = 3
    private static let maximumAddresses = 4
    private static let maximumBytes = 4 * 1024 * 1024
    private static let maximumDuration: TimeInterval = 45
    private static let curlPath = "/usr/bin/curl"

    static func fetch(_ initialURL: URL) async throws -> Result {
        async let happ = try? fetch(initialURL, agentOverride: "Happ/2.0")
        async let clash = try? fetch(initialURL, agentOverride: "Clash.Meta/1.19")
        async let sing = try? fetch(initialURL, agentOverride: "sing-box/1.14.6")
        let primary: Swift.Result<Result, Error>
        do { primary = .success(try await fetch(initialURL, agentOverride: nil)) }
        catch { primary = .failure(error) }
        let variants = await [try? primary.get(), happ, clash, sing].compactMap { $0 }
        try Task.checkCancellation()
        guard var first = variants.first else { return try primary.get() }
        first.alternatives = variants.dropFirst().map(\.data)
        return first
    }

    static func fetch(_ initialURL: URL, agentOverride: String?) async throws -> Result {
        guard validHTTPSURL(initialURL) else { throw FetchError.invalidURL }
        var currentURL = initialURL
        let deadline = Date().addingTimeInterval(agentOverride != nil ? 12 : maximumDuration)

        for redirectCount in 0...maximumRedirects {
            guard validHTTPSURL(currentURL),
                  let host = currentURL.host?.lowercased() else {
                throw FetchError.redirectRejected
            }

            let addresses: [String]
            do {
                addresses = try await Task.detached(priority: .utility) {
                    try resolvePublicAddresses(for: host)
                }.value
            } catch {
                throw FetchError.resolutionFailed
            }

            var response: CurlResult?
            var responseData: Data?
            for address in addresses.prefix(maximumAddresses) {
                let remaining = deadline.timeIntervalSinceNow
                guard remaining > 0 else { throw FetchError.transferFailed }
                do {
                    let result = try await performCurl(url: currentURL, host: host, address: address,
                                                       timeout: min(20, max(1, Int(remaining))), agentOverride: agentOverride)
                    response = result.0
                    responseData = result.1
                    break
                } catch FetchError.transferFailed {
                    continue
                }
            }

            guard let response else { throw FetchError.transferFailed }
            if (200..<300).contains(response.statusCode) {
                guard let responseData else { throw FetchError.badResponse }
                let provider = parseProviderInfo(
                    userinfo: response.userinfo, title: response.title,
                    updateInterval: response.updateInterval, announce: response.announce,
                    supportURL: response.supportURL
                )
                return Result(data: responseData, finalURL: currentURL, provider: provider)
            }

            guard [301, 302, 303, 307, 308].contains(response.statusCode),
                  redirectCount < maximumRedirects,
                  let location = response.redirectURL,
                  !location.isEmpty,
                  let redirected = URL(string: location, relativeTo: currentURL)?.absoluteURL,
                  isAllowedRedirect(redirected, from: currentURL) else {
                throw FetchError.redirectRejected
            }
            currentURL = redirected
        }
        throw FetchError.redirectRejected
    }

    static func isAllowedRedirect(_ redirected: URL, from current: URL) -> Bool {
        validHTTPSURL(redirected)
            && redirected.host?.caseInsensitiveCompare(current.host ?? "") == .orderedSame
            && (redirected.port ?? 443) == (current.port ?? 443)
    }

    static func validHTTPSURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.fragment == nil,
              !host.hasSuffix(".local"), !host.hasSuffix(".internal"),
              host != "localhost", !host.hasSuffix(".localhost"),
              !isIPAddressLiteral(host),
              host.utf8.count <= 253,
              host.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil else {
            return false
        }
        let dnsName = host.hasSuffix(".") ? String(host.dropLast()) : host
        let labels = dnsName.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.allSatisfy { label in
            label.count <= 63 && !label.isEmpty
                && label.first != "-" && label.last != "-"
        }
    }

    private static func isIPAddressLiteral(_ host: String) -> Bool {
        if host.contains(":") || host.allSatisfy({ $0.isNumber || $0 == "." }) { return true }
        var address = in_addr()
        return host.withCString { inet_aton($0, &address) == 1 }
    }

    // MARK: - Заголовки провайдера

    /// Разбирает стандартные заголовки подписки. Все поля опциональны и
    /// ограничены по длине: заголовки приходят от внешнего сервера и попадают
    /// в UI, поэтому обрезаем их до разумных размеров. Если осмысленных
    /// заголовков нет вовсе — возвращаем nil, карточка провайдера тогда
    /// показывает только название хоста и время обновления.
    static func parseProviderInfo(userinfo: String?, title: String?,
                                  updateInterval: String?, announce: String?,
                                  supportURL: String?) -> ProviderInfo? {
        var info = ProviderInfo()

        if let title {
            // Happ/панели могут отдавать название как "base64:<...>".
            let value = String(decodePossiblyBase64(title).prefix(200))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            info.title = value.isEmpty ? nil : value
        }

        if let updateInterval, let hours = Int(updateInterval.trimmingCharacters(in: .whitespaces)),
           hours > 0, hours <= 8760 {
            info.updateIntervalHours = hours
        }

        if let announce {
            // Объявления тоже встречаются в виде "base64:<...>" — декодируем,
            // чтобы пользователь не видел полотно base64 в карточке.
            let value = String(decodePossiblyBase64(announce).prefix(1000))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            info.announce = value.isEmpty ? nil : value
        }

        if let supportURL {
            let value = String(supportURL.trimmingCharacters(in: .whitespaces).prefix(500))
            // Ссылка может попасть в UI — разрешаем только HTTPS.
            if let url = URL(string: value), url.scheme?.lowercased() == "https", url.host != nil {
                info.supportURL = value
            }
        }

        if let userinfo {
            for pair in userinfo.split(separator: ";") {
                let parts = pair.split(separator: "=", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let key = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
                let rawValue = parts[1].trimmingCharacters(in: .whitespaces)
                switch key {
                case "upload": info.uploadBytes = parseByteCount(rawValue)
                case "download": info.downloadBytes = parseByteCount(rawValue)
                case "total": info.totalBytes = parseByteCount(rawValue)
                case "expire":
                    // Unix-секунды; 0 означает «без срока».
                    if let seconds = Double(rawValue), seconds > 0, seconds < 41_000_000_000 {
                        info.expiresAt = Date(timeIntervalSince1970: seconds)
                    }
                default: continue
                }
            }
        }

        return info == ProviderInfo() ? nil : info
    }

    /// Панели кодируют человекочитаемые поля как "base64:<...>". Если префикса
    /// нет или содержимое не декодируется в UTF-8 — возвращаем исходный текст.
    private static func decodePossiblyBase64(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.lowercased().hasPrefix("base64:") else { return value }
        let encoded = String(value.dropFirst("base64:".count))
            .trimmingCharacters(in: .whitespaces)
        guard let data = Data(base64Encoded: encoded),
              let decoded = String(data: data, encoding: .utf8) else { return value }
        return decoded
    }

    private static func parseByteCount(_ raw: String) -> UInt64? {
        if let value = UInt64(raw) { return value }
        if let value = Double(raw), value >= 0, value < 1e18 { return UInt64(value) }
        return nil
    }

    static func resolvePublicAddresses(for host: String) throws -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP

        var first: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, nil, &hints, &first)
        guard status == 0, let first else { throw FetchError.resolutionFailed }
        defer { freeaddrinfo(first) }

        var addresses: [String] = []
        var current: UnsafeMutablePointer<addrinfo>? = first
        while let entry = current?.pointee {
            if let address = entry.ai_addr {
                if entry.ai_family == AF_INET,
                   entry.ai_addrlen >= socklen_t(MemoryLayout<sockaddr_in>.size) {
                    let socketAddress = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                    let bytes = ipv4Bytes(socketAddress.sin_addr)
                    guard isPublicIPv4(bytes) else { throw FetchError.unsafeAddress }
                    addresses.append(bytes.map(String.init).joined(separator: "."))
                } else if entry.ai_family == AF_INET6,
                          entry.ai_addrlen >= socklen_t(MemoryLayout<sockaddr_in6>.size) {
                    let socketAddress = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee }
                    guard socketAddress.sin6_scope_id == 0 else { throw FetchError.unsafeAddress }
                    let bytes = withUnsafeBytes(of: socketAddress.sin6_addr) { Array($0) }
                    guard isPublicIPv6(bytes) else { throw FetchError.unsafeAddress }
                    guard let text = ipv6String(socketAddress.sin6_addr) else { throw FetchError.resolutionFailed }
                    addresses.append("[\(text)]")
                }
            }
            current = entry.ai_next
        }

        var unique: [String] = []
        var seen = Set<String>()
        for address in addresses where seen.insert(address).inserted {
            unique.append(address)
        }
        guard !unique.isEmpty, unique.count <= 16 else { throw FetchError.resolutionFailed }
        return unique
    }

    private static func ipv4Bytes(_ address: in_addr) -> [UInt8] {
        let value = UInt32(bigEndian: address.s_addr)
        return [UInt8(value >> 24), UInt8((value >> 16) & 0xff), UInt8((value >> 8) & 0xff), UInt8(value & 0xff)]
    }

    static func isPublicIPv4(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 4 else { return false }
        let a = bytes[0], b = bytes[1], c = bytes[2]
        if a == 0 || a == 10 || a == 127 || a >= 224 { return false }
        if a == 100 && (64...127).contains(b) { return false }
        if a == 169 && b == 254 { return false }
        if a == 172 && (16...31).contains(b) { return false }
        if a == 192 && b == 168 { return false }
        if a == 192 && b == 0 && c == 0 { return false }
        if a == 192 && b == 0 && c == 2 { return false }
        if a == 192 && b == 88 && c == 99 { return false }
        if a == 198 && (b == 18 || b == 19) { return false }
        if a == 198 && b == 51 && c == 100 { return false }
        if a == 203 && b == 0 && c == 113 { return false }
        return true
    }

    static func isPublicIPv6(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return false }
        if bytes.prefix(10).allSatisfy({ $0 == 0 }), bytes[10] == 0xff, bytes[11] == 0xff {
            return isPublicIPv4(Array(bytes.suffix(4)))
        }
        // Accept global unicast 2000::/3 only. Exclude protocol-assignment,
        // documentation, and 6to4 ranges within that block.
        guard bytes[0] & 0xe0 == 0x20 else { return false }
        if bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] <= 0x01 { return false }
        if bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x0d && bytes[3] == 0xb8 { return false }
        if bytes[0] == 0x20 && bytes[1] == 0x02 { return false }
        if bytes[0] == 0x3f && bytes[1] & 0xf0 == 0xf0 { return false }
        return true
    }

    private static func ipv6String(_ address: in6_addr) -> String? {
        var value = address
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &value, &buffer, socklen_t(buffer.count)) != nil else { return nil }
        return String(cString: buffer)
    }

    private static func performCurl(url: URL, host: String, address: String,
                                    timeout: Int, agentOverride: String?) async throws -> (CurlResult, Data) {
        try await Task.detached(priority: .utility) {
            try performCurlBlocking(url: url, host: host, address: address, timeout: timeout, agentOverride: agentOverride)
        }.value
    }

    private static func performCurlBlocking(url: URL, host: String, address: String,
                                            timeout: Int, agentOverride: String?) throws -> (CurlResult, Data) {
        guard FileManager.default.isExecutableFile(atPath: curlPath) else { throw FetchError.transferFailed }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("wisp-subscription-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }

        let metadataURL = directory.appendingPathComponent("metadata")
        guard FileManager.default.createFile(atPath: metadataURL.path, contents: nil,
                                             attributes: [.posixPermissions: 0o600]) else {
            throw FetchError.transferFailed
        }
        let metadataHandle = try FileHandle(forWritingTo: metadataURL)
        let bodyURL = directory.appendingPathComponent("body")
        let configURL = directory.appendingPathComponent("request.curlrc")
        let config = makeCurlConfig(url: url, host: host, address: address,
                                    bodyURL: bodyURL, timeout: timeout, agentOverride: agentOverride)
        guard FileManager.default.createFile(atPath: configURL.path, contents: Data(config.utf8),
                                             attributes: [.posixPermissions: 0o600]) else {
            try? metadataHandle.close()
            throw FetchError.transferFailed
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: curlPath)
        process.arguments = ["--disable", "--config", configURL.path]
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = metadataHandle
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            if process.isRunning { process.terminate() }
            try? metadataHandle.close()
            throw FetchError.transferFailed
        }
        try metadataHandle.close()

        let metadataData = try Data(contentsOf: metadataURL)
        guard process.terminationStatus == 0 else {
            if process.terminationStatus == 63 { throw FetchError.tooLarge }
            throw FetchError.transferFailed
        }
        guard let metadata = String(data: metadataData, encoding: .utf8),
              let statusLine = metadata.split(separator: "\n").first(where: { $0.hasPrefix("WISP_STATUS:") }),
              let statusCode = Int(statusLine.dropFirst("WISP_STATUS:".count)) else {
            throw FetchError.badResponse
        }
        let redirectLine = metadata.split(separator: "\n").first(where: { $0.hasPrefix("WISP_REDIRECT:") })
        let redirectURL = redirectLine.map { String($0.dropFirst("WISP_REDIRECT:".count)) }
        func headerValue(_ prefix: String) -> String? {
            metadata.split(separator: "\n").first(where: { $0.hasPrefix(prefix) })
                .map { String($0.dropFirst(prefix.count)) }
        }

        let values = try bodyURL.resourceValues(forKeys: [.fileSizeKey])
        guard let size = values.fileSize else { throw FetchError.badResponse }
        guard size <= maximumBytes else { throw FetchError.tooLarge }
        let result = CurlResult(
            statusCode: statusCode,
            redirectURL: redirectURL,
            userinfo: headerValue("WISP_H_USERINFO:"),
            title: headerValue("WISP_H_TITLE:"),
            updateInterval: headerValue("WISP_H_INTERVAL:"),
            announce: headerValue("WISP_H_ANNOUNCE:"),
            supportURL: headerValue("WISP_H_SUPPORT:")
        )
        return (result, try Data(contentsOf: bodyURL))
    }

    static func makeCurlConfig(url: URL, host: String, address: String,
                               bodyURL: URL, timeout: Int, agentOverride: String? = nil) -> String {
        let port = url.port ?? 443
        let resolveAddress = "\(host):\(port):\(address)"
        // Providers can return different credentials to browsers and VPN clients.
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let client = version.map { "Wisp/\($0)" } ?? "Wisp"
        let agent = agentOverride ?? "\(client) (macOS)"
        return [
            "silent",
            "show-error",
            "globoff",
            "disallow-username-in-url",
            "proto = \"=https\"",
            "connect-timeout = \(min(8, timeout))",
            "max-time = \(timeout)",
            "limit-rate = \"256K\"",
            "max-filesize = \(maximumBytes)",
            "proxy = \"\"",
            "noproxy = \"*\"",
            "user-agent = \"\(escapeConfig(agent))\"",
            "header = \"Accept: text/plain, */*;q=0.8\"",
            "resolve = \"\(escapeConfig(resolveAddress))\"",
            "output = \"\(escapeConfig(bodyURL.path))\"",
            "write-out = \"WISP_STATUS:%{http_code}\\nWISP_REDIRECT:%{redirect_url}\\nWISP_H_USERINFO:%header{subscription-userinfo}\\nWISP_H_TITLE:%header{profile-title}\\nWISP_H_INTERVAL:%header{profile-update-interval}\\nWISP_H_ANNOUNCE:%header{announce}\\nWISP_H_SUPPORT:%header{support-url}\\n\"",
            "url = \"\(escapeConfig(url.absoluteString))\"",
        ].joined(separator: "\n") + "\n"
    }

    private static func escapeConfig(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "%0D")
            .replacingOccurrences(of: "\n", with: "%0A")
    }
}
