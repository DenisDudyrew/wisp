import Foundation
import CryptoKit
import Darwin

/// Хранилище конфигов в JSON-файлах (~/Library/Application Support/Wisp/, права 0600).
/// Keychain сознательно не используется: приложение подписывается ad-hoc, у ad-hoc
/// подписи cdhash меняется при каждой сборке, и ACL Keychain-записей перестаёт
/// доверять обновлённому бинарю — macOS начинает спрашивать пароль связки по каждой
/// записи при каждом обновлении. Файл с правами 0600 даёт тот же уровень защиты
/// (доступ только у процессов этого пользователя), но не зависит от подписи.
/// Так же хранят конфиги v2rayN, Clash Verge и другие клиенты.
final class ConfigStore {
    struct StoredConfig: Codable, Identifiable, Equatable {
        let id: String
        var name: String
        var protocolLabel: String
        var server: String
        var port: UInt16
        var rawUri: String
        var subscriptionId: String? = nil

        var outboundTag: String { id.components(separatedBy: "-").last ?? id }
    }

    struct StoredSubscription: Codable, Identifiable, Equatable {
        let id: String
        var name: String
        var url: String
        var updatedAt: Date?
        var configIds: [String]
        // Метаданные провайдера из заголовков подписки (опциональны:
        // старые записи хранилища декодируются с nil в этих полях).
        var providerTitle: String? = nil
        var updateIntervalHours: Int? = nil
        var uploadBytes: UInt64? = nil
        var downloadBytes: UInt64? = nil
        var totalBytes: UInt64? = nil
        var expiresAt: Date? = nil
        var announce: String? = nil
        var supportURL: String? = nil
        var importWarning: String? = nil
        var lastFailure: String?
        var retryAt: Date?
        var nextRefresh: Date {
            retryAt ?? updatedAt?.addingTimeInterval(Double(updateIntervalHours ?? 12) * 3600) ?? .distantPast
        }

        /// Израсходованный трафик по отчёту провайдера (upload + download).
        var usedBytes: UInt64? {
            guard let upload = uploadBytes, let download = downloadBytes else { return nil }
            let (sum, overflow) = upload.addingReportingOverflow(download)
            return overflow ? nil : sum
        }
    }

    static let shared = ConfigStore(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wisp", isDirectory: true)
    )

    private let lock = NSLock()
    private let directory: URL
    private let configsFile: URL
    private let subscriptionsFile: URL

    init(directory: URL) {
        self.directory = directory
        configsFile = directory.appendingPathComponent("configs.json")
        subscriptionsFile = directory.appendingPathComponent("subscriptions.json")
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        // Tombstones точечных удалений больше не используются: подписка
        // удаляется целиком. Старое состояние просто убираем с диска.
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent("subscription-tombstones.json")
        )
        hardenStoragePermissions()
        repairStoredPorts()
    }

    // MARK: - Persistence

    private func loadFile<T: Codable>(_ type: [String: T].Type, from url: URL) -> [String: T] {
        guard storageIsPrivate,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fileSize = attributes[.size] as? NSNumber,
              fileSize.uint64Value <= UInt64(Self.maxStoredFileBytes),
              let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode(type, from: data)
        else { return [:] }
        return dict
    }

    @discardableResult
    private func saveFile<T: Codable>(_ dict: [String: T], to url: URL) -> Bool {
        guard storageIsPrivate,
              let data = try? JSONEncoder().encode(dict),
              data.count <= Self.maxStoredFileBytes else { return false }
        do {
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }

    private var storageIsPrivate: Bool {
        guard isOwnedPrivateDirectory(directory.path) else { return false }
        return [configsFile, subscriptionsFile].allSatisfy { url in
            var info = stat()
            let result = lstat(url.path, &info)
            if result != 0 && errno == ENOENT { return true }
            return result == 0 && info.st_uid == getuid()
                && info.st_mode & S_IFMT == S_IFREG
                && info.st_mode & 0o077 == 0
        }
    }

    private func hardenStoragePermissions() {
        guard isOwnedPrivateDirectory(directory.path, requirePrivateMode: false) else { return }
        _ = chmod(directory.path, 0o700)
        for url in [configsFile, subscriptionsFile] {
            var info = stat()
            guard lstat(url.path, &info) == 0,
                  info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG else { continue }
            _ = chmod(url.path, 0o600)
        }
    }

    private func isOwnedPrivateDirectory(_ path: String, requirePrivateMode: Bool = true) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0,
              info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFDIR else { return false }
        return !requirePrivateMode || info.st_mode & 0o077 == 0
    }

    private func loadConfigDict() -> [String: StoredConfig] {
        loadFile([String: StoredConfig].self, from: configsFile)
    }

    private func loadSubscriptionDict() -> [String: StoredSubscription] {
        loadFile([String: StoredSubscription].self, from: subscriptionsFile)
    }

    /// Old versions could store an explicit port 80 as a protocol's default.
    private func repairStoredPorts() {
        var configs = loadConfigDict()
        var changed = false
        for (id, config) in configs where config.port != 80 && config.rawUri.contains(":80") {
            guard let parsed = try? parseConfig(input: config.rawUri), parsed.port == 80 else { continue }
            configs[id]?.port = parsed.port
            changed = true
        }
        if changed { saveFile(configs, to: configsFile) }
    }

    // MARK: - Configs

    func loadAll() -> [StoredConfig] {
        lock.lock()
        defer { lock.unlock() }
        return loadConfigDict().values
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    @discardableResult
    func save(_ config: StoredConfig) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var dict = loadConfigDict()
        dict[config.id] = config
        return saveFile(dict, to: configsFile)
    }

    /// Удаление одиночной точки — только для добавленных вручную.
    /// Точки подписки по отдельности не удаляются: подписка — источник
    /// истины о своём составе, поэтому её удаляют целиком (deleteSubscription).
    func delete(id: String) {
        lock.lock()
        defer { lock.unlock() }
        var dict = loadConfigDict()
        dict.removeValue(forKey: id)
        saveFile(dict, to: configsFile)
    }

    /// Удаляет подписку и все её точки. Повторное добавление той же ссылки
    /// начинается с чистого листа: никаких запомненных удалений не остаётся.
    func deleteSubscription(id: String) throws {
        lock.lock()
        defer { lock.unlock() }
        var subscriptions = loadSubscriptionDict()
        let previousSubscriptions = subscriptions
        subscriptions.removeValue(forKey: id)
        guard saveFile(subscriptions, to: subscriptionsFile) else { throw SubscriptionError.storage }
        let configs = loadConfigDict().filter { $0.value.subscriptionId != id }
        guard saveFile(configs, to: configsFile) else {
            _ = saveFile(previousSubscriptions, to: subscriptionsFile)
            throw SubscriptionError.storage
        }
    }

    func rawUri(for id: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return loadConfigDict()[id]?.rawUri
    }

    func allRawUris() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return loadConfigDict().values.map(\.rawUri)
    }

    // MARK: - Import

    func importUri(_ raw: String) throws -> (configs: [StoredConfig], addedCount: Int, warning: String?) {
        guard raw.utf8.count <= Self.maxSubscriptionBytes else {
            throw SubscriptionError.payloadTooLarge
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed: [ConfigInfo]
        let warning: String?
        do {
            if !trimmed.hasPrefix("{"), !trimmed.hasPrefix("["), !trimmed.hasPrefix("proxies:"),
               trimmed.contains("://"), !trimmed.contains("\n"), !trimmed.contains(" ") {
                parsed = [try parseConfig(input: trimmed)]
                warning = nil
            } else {
                let report = try parseSubscriptionReport(content: raw)
                parsed = report.configs
                warning = report.skipped.importWarning
            }
        } catch {
            throw userFacingCoreError(error)
        }
        guard !parsed.isEmpty else { throw SubscriptionError.noUsableProfiles(warning) }
        let configs = parsed.map { info in
            StoredConfig(
                id: info.id,
                name: info.name,
                protocolLabel: info.protocol,
                server: info.server,
                port: info.port,
                rawUri: info.rawUri
            )
        }
        lock.lock()
        defer { lock.unlock() }
        var dict = loadConfigDict()
        let previousCount = dict.count
        for config in configs {
            dict[config.id] = config
        }
        try validateConfigStore(dict)
        guard saveFile(dict, to: configsFile) else {
            throw SubscriptionError.storage
        }
        return (configs, dict.count - previousCount, warning)
    }

    // MARK: - Subscriptions

    func loadSubscriptions() -> [StoredSubscription] {
        lock.lock()
        defer { lock.unlock() }
        return loadSubscriptionDict().values
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func recordFailure(id: String, reason: String) {
        lock.withLock {
            var sources = loadSubscriptionDict()
            guard var source = sources[id] else { return }
            source.lastFailure = reason
            source.retryAt = Date().addingTimeInterval(600)
            sources[id] = source
            _ = saveFile(sources, to: subscriptionsFile)
        }
    }

    func refreshSubscription(
        url rawURL: String,
        existingOnly: Bool = false,
        fetch: (URL) async throws -> SubscriptionFetcher.Result = SubscriptionFetcher.fetch
    ) async throws -> StoredSubscription {
        guard rawURL.utf8.count <= Self.maxSubscriptionURLBytes else {
            throw SubscriptionError.invalidURL
        }
        let value = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), !host.isEmpty,
              host != "localhost", !host.hasSuffix(".localhost"),
              !host.hasSuffix(".local"), !host.hasSuffix(".internal"),
              !isIPAddressLiteral(host)
        else { throw SubscriptionError.invalidURL }

        let fetched: SubscriptionFetcher.Result
        do {
            fetched = try await fetch(url)
        } catch SubscriptionFetcher.FetchError.tooLarge {
            throw SubscriptionError.tooLarge
        } catch SubscriptionFetcher.FetchError.invalidURL {
            throw SubscriptionError.invalidURL
        } catch SubscriptionFetcher.FetchError.unsafeAddress {
            throw SubscriptionError.unsafeDestination
        } catch SubscriptionFetcher.FetchError.resolutionFailed {
            throw SubscriptionError.resolutionFailed
        } catch SubscriptionFetcher.FetchError.redirectRejected {
            throw SubscriptionError.redirectRejected
        } catch {
            throw SubscriptionError.badResponse
        }
        let contents = ([fetched.data] + fetched.alternatives).compactMap { String(data: $0, encoding: .utf8) }
        guard !contents.isEmpty else { throw SubscriptionError.invalidEncoding }
        let report: SubscriptionImport
        do {
            report = try mergeSubscriptionFormats(contents: contents)
        } catch {
            throw userFacingCoreError(error)
        }
        let parsed = report.configs
        try Task.checkCancellation()
        let warning = report.skipped.importWarning
        guard !parsed.isEmpty else { throw SubscriptionError.noUsableProfiles(warning) }
        guard parsed.count <= Self.maxSubscriptionConfigs else { throw SubscriptionError.tooManyConfigs }

        let id = subscriptionID(for: value)
        let stored = parsed.map { info in
            StoredConfig(
                id: "sub-\(id)-\(info.id)",
                name: info.name,
                protocolLabel: info.protocol,
                server: info.server,
                port: info.port,
                rawUri: info.rawUri,
                subscriptionId: id
            )
        }

        return try lock.withLock {
            let previous = loadSubscriptionDict()[id]
            if existingOnly, previous == nil { throw CancellationError() }

            var configDict = loadConfigDict()
            let originalConfigDict = configDict
            for config in stored {
                configDict[config.id] = config
            }
            let keep = Set(stored.map(\.id))
            let stale = (previous?.configIds ?? []).filter { !keep.contains($0) }
            stale.forEach { configDict.removeValue(forKey: $0) }
            try validateConfigStore(configDict)
            guard saveFile(configDict, to: configsFile) else {
                throw SubscriptionError.storage
            }

            let provider = fetched.provider
            let subscription = StoredSubscription(
                id: id,
                name: provider?.title ?? url.host ?? value,
                url: value,
                updatedAt: Date(),
                configIds: stored.map(\.id),
                providerTitle: provider?.title,
                updateIntervalHours: provider?.updateIntervalHours,
                uploadBytes: provider?.uploadBytes,
                downloadBytes: provider?.downloadBytes,
                totalBytes: provider?.totalBytes,
                expiresAt: provider?.expiresAt,
                announce: provider?.announce,
                supportURL: provider?.supportURL,
                importWarning: warning
            )
            var subDict = loadSubscriptionDict()
            subDict[id] = subscription
            guard saveFile(subDict, to: subscriptionsFile) else {
                // Keep the previous subscription's config IDs valid if metadata persistence fails.
                _ = saveFile(originalConfigDict, to: configsFile)
                throw SubscriptionError.storage
            }

            return subscription
        }
    }

    private func validateConfigStore(_ configs: [String: StoredConfig]) throws {
        guard configs.count <= Self.maxSubscriptionConfigs else {
            throw SubscriptionError.tooManyConfigs
        }
        var totalBytes = 0
        for config in configs.values {
            let (next, overflow) = totalBytes.addingReportingOverflow(config.rawUri.utf8.count)
            guard !overflow, next <= Self.maxSubscriptionBytes else {
                throw SubscriptionError.payloadTooLarge
            }
            totalBytes = next
        }
    }

    private func subscriptionID(for url: String) -> String {
        SHA256.hash(data: Data(url.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static let maxSubscriptionBytes = 4 * 1024 * 1024
    private static let maxSubscriptionConfigs = 512
    private static let maxSubscriptionURLBytes = 8 * 1024
    private static let maxStoredFileBytes = 16 * 1024 * 1024

    private func isIPAddressLiteral(_ host: String) -> Bool {
        guard !host.isEmpty else { return false }
        if host.contains(":") || host.allSatisfy({ $0.isNumber || $0 == "." }) { return true }
        var address = in_addr()
        return host.withCString { inet_aton($0, &address) == 1 }
    }

    private func userFacingCoreError(_ error: Error) -> Error {
        guard let error = error as? WispError else { return error }
        switch error {
        case .InputTooLarge:
            return SubscriptionError.payloadTooLarge
        case .TooManyProfiles:
            return SubscriptionError.tooManyConfigs
        case .UnsupportedTransport:
            return SubscriptionError.unsupportedTransport
        case .EmptySubscription:
            return SubscriptionError.noUsableProfiles(nil)
        default:
            return error
        }
    }

    enum SubscriptionError: LocalizedError {
        case invalidURL
        case badResponse
        case invalidEncoding
        case noUsableProfiles(String?)
        case unsupportedTransport
        case storage
        case tooLarge
        case tooManyConfigs
        case payloadTooLarge
        case unsafeDestination
        case resolutionFailed
        case redirectRejected

        var errorDescription: String? {
            switch self {
            case .invalidURL: "Нужна HTTPS-ссылка на подписку"
            case .badResponse: "Сервер подписки вернул ошибку"
            case .invalidEncoding: "Ответ подписки не в UTF-8"
            case .noUsableProfiles(let warning): warning ?? "Не найдено поддерживаемых точек. Проверьте ссылку или список."
            case .unsupportedTransport: "Wisp не поддерживает транспорт этой точки"
            case .storage: "Не удалось сохранить изменения на диск"
            case .tooLarge: "Ответ подписки больше 4 МБ"
            case .tooManyConfigs: "В подписке больше 512 конфигураций"
            case .payloadTooLarge: "Профили вместе превышают лимит 4 МБ"
            case .unsafeDestination: "Адрес подписки указывает на локальную или зарезервированную сеть"
            case .resolutionFailed: "Не удалось безопасно определить публичный адрес сервера подписки"
            case .redirectRejected: "Редирект подписки должен оставаться на том же HTTPS-хосте"
            }
        }
    }
}

private extension SkippedProfiles {
    var importWarning: String? {
        var reasons: [String] = []
        func add(_ reason: String, count: UInt32, lines: [UInt32]) {
            guard count > 0 else { return }
            if lines.isEmpty {
                reasons.append("\(reason) — \(count)")
                return
            }
            let examples = lines.map(String.init).joined(separator: ", ")
            let suffix = Int(count) > lines.count ? ", …" : ""
            reasons.append("\(reason) — \(count) (строки \(examples)\(suffix))")
        }
        add("неподдерживаемый транспорт", count: unsupportedTransport, lines: unsupportedTransportLines)
        add("неподдерживаемый формат ссылки", count: unsupportedScheme, lines: unsupportedSchemeLines)
        add("некорректная конфигурация", count: invalid, lines: invalidLines)
        return reasons.isEmpty ? nil : "Пропущенные точки: " + reasons.joined(separator: ", ")
    }
}
