import Foundation
import CryptoKit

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
    }

    struct StoredSubscription: Codable, Identifiable, Equatable {
        let id: String
        var name: String
        var url: String
        var updatedAt: Date?
        var configIds: [String]
    }

    static let shared = ConfigStore()

    private let lock = NSLock()
    private let directory: URL
    private let configsFile: URL
    private let subscriptionsFile: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        directory = appSupport.appendingPathComponent("Wisp", isDirectory: true)
        configsFile = directory.appendingPathComponent("configs.json")
        subscriptionsFile = directory.appendingPathComponent("subscriptions.json")
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    // MARK: - Persistence

    private func loadFile<T: Codable>(_ type: [String: T].Type, from url: URL) -> [String: T] {
        guard let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode(type, from: data)
        else { return [:] }
        return dict
    }

    @discardableResult
    private func saveFile<T: Codable>(_ dict: [String: T], to url: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(dict) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }

    private func loadConfigDict() -> [String: StoredConfig] {
        loadFile([String: StoredConfig].self, from: configsFile)
    }

    private func loadSubscriptionDict() -> [String: StoredSubscription] {
        loadFile([String: StoredSubscription].self, from: subscriptionsFile)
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

    func delete(id: String) {
        lock.lock()
        defer { lock.unlock() }
        var dict = loadConfigDict()
        dict.removeValue(forKey: id)
        saveFile(dict, to: configsFile)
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

    func importUri(_ raw: String) throws -> [StoredConfig] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed: [ConfigInfo]
        if trimmed.contains("://"), !trimmed.contains("\n"), !trimmed.contains(" ") {
            parsed = [try parseConfig(input: trimmed)]
        } else {
            parsed = try parseSubscriptionContent(content: trimmed)
        }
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
        for config in configs {
            dict[config.id] = config
        }
        guard saveFile(dict, to: configsFile) else {
            throw SubscriptionError.storage
        }
        return configs
    }

    // MARK: - Subscriptions

    func loadSubscriptions() -> [StoredSubscription] {
        lock.lock()
        defer { lock.unlock() }
        return loadSubscriptionDict().values
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Fetches a subscription, persists its nodes, then removes nodes no longer in the feed.
    func refreshSubscription(url rawURL: String) async throws -> StoredSubscription {
        let value = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value),
              url.scheme?.lowercased() == "https",
              url.host != nil
        else { throw SubscriptionError.invalidURL }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        // Some share-link providers return a body only to browser-like clients.
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X) AppleWebKit/605.1.15 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("text/plain, */*;q=0.8", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode)
        else { throw SubscriptionError.badResponse }
        guard let content = String(data: data, encoding: .utf8) else {
            throw SubscriptionError.invalidEncoding
        }

        let parsed = try parseSubscriptionContent(content: content)
        guard !parsed.isEmpty else { throw SubscriptionError.empty }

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

        lock.lock()
        defer { lock.unlock() }
        let previous = loadSubscriptionDict()[id]

        var configDict = loadConfigDict()
        for config in stored {
            configDict[config.id] = config
        }
        guard saveFile(configDict, to: configsFile) else {
            throw SubscriptionError.storage
        }

        let subscription = StoredSubscription(
            id: id,
            name: url.host ?? value,
            url: value,
            updatedAt: Date(),
            configIds: stored.map(\.id)
        )
        var subDict = loadSubscriptionDict()
        subDict[id] = subscription
        guard saveFile(subDict, to: subscriptionsFile) else {
            throw SubscriptionError.storage
        }

        // Remove nodes that disappeared from the feed.
        let keep = Set(stored.map(\.id))
        let stale = (previous?.configIds ?? []).filter { !keep.contains($0) }
        if !stale.isEmpty {
            var refreshed = loadConfigDict()
            stale.forEach { refreshed.removeValue(forKey: $0) }
            saveFile(refreshed, to: configsFile)
        }
        return subscription
    }

    private func subscriptionID(for url: String) -> String {
        SHA256.hash(data: Data(url.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    enum SubscriptionError: LocalizedError {
        case invalidURL
        case badResponse
        case invalidEncoding
        case empty
        case storage

        var errorDescription: String? {
            switch self {
            case .invalidURL: "Нужна HTTPS-ссылка на подписку"
            case .badResponse: "Сервер подписки вернул ошибку"
            case .invalidEncoding: "Ответ подписки не в UTF-8"
            case .empty: "В подписке не нашлось поддерживаемых конфигов"
            case .storage: "Не удалось сохранить подписку на диск"
            }
        }
    }
}
