import Foundation
import Security
import CryptoKit

/// Хранилище конфигов в Keychain (shared access group — доступно и из extension).
/// Ключ = id конфига (fnv1a от URI), значение = JSON метаданных + raw URI.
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
    private let service = "com.denisdudyrew.wisp.configs"
    private let subscriptionService = "com.denisdudyrew.wisp.subscriptions"

    private init() {}

    func loadAll() -> [StoredConfig] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccessGroup as String: SharedConfig.keychainGroup,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]]
        else { return [] }

        return items.compactMap { item in
            guard let data = item[kSecValueData as String] as? Data,
                  let cfg = try? JSONDecoder().decode(StoredConfig.self, from: data)
            else { return nil }
            return cfg
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    @discardableResult
    func save(_ config: StoredConfig) -> Bool {
        guard let data = try? JSONEncoder().encode(config) else { return false }
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: config.id,
            kSecAttrAccessGroup as String: SharedConfig.keychainGroup,
        ]
        SecItemDelete(base as CFDictionary)
        var attrs = base
        attrs[kSecAttrLabel as String] = "Wisp: \(config.name)"
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }

    func importUri(_ raw: String) throws -> [StoredConfig] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed: [ConfigInfo]
        if trimmed.contains("://"), !trimmed.contains("\n"), !trimmed.contains(" ") {
            parsed = [try parseConfig(input: trimmed)]
        } else {
            parsed = try parseSubscriptionContent(content: trimmed)
        }
        var savedIDs: [String] = []
        let configs = parsed.map { info in
            let cfg = StoredConfig(
                id: info.id,
                name: info.name,
                protocolLabel: info.protocol,
                server: info.server,
                port: info.port,
                rawUri: info.rawUri
            )
            return cfg
        }
        for config in configs {
            guard save(config) else {
                savedIDs.forEach { delete(id: $0) }
                throw SubscriptionError.storage
            }
            savedIDs.append(config.id)
        }
        return configs
    }

    func loadSubscriptions() -> [StoredSubscription] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: subscriptionService,
            kSecAttrAccessGroup as String: SharedConfig.keychainGroup,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]]
        else { return [] }

        return items.compactMap { item in
            guard let data = item[kSecValueData as String] as? Data else { return nil }
            return try? JSONDecoder().decode(StoredSubscription.self, from: data)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Fetches a subscription, persists its nodes, then removes nodes no longer in the feed.
    /// The subscription URL is stored in Keychain because providers often put access tokens in it.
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
        let previous = loadSubscriptions().first { $0.id == id }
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

        var savedIDs: [String] = []
        for config in stored {
            guard save(config) else {
                savedIDs.forEach { delete(id: $0) }
                throw SubscriptionError.storage
            }
            savedIDs.append(config.id)
        }

        let subscription = StoredSubscription(
            id: id,
            name: url.host ?? value,
            url: value,
            updatedAt: Date(),
            configIds: savedIDs
        )
        guard save(subscription) else {
            savedIDs.forEach { delete(id: $0) }
            throw SubscriptionError.storage
        }

        let keep = Set(savedIDs)
        previous?.configIds.filter { !keep.contains($0) }.forEach { delete(id: $0) }
        return subscription
    }

    private func save(_ subscription: StoredSubscription) -> Bool {
        guard let data = try? JSONEncoder().encode(subscription) else { return false }
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: subscriptionService,
            kSecAttrAccount as String: subscription.id,
            kSecAttrAccessGroup as String: SharedConfig.keychainGroup,
        ]
        SecItemDelete(base as CFDictionary)
        var attrs = base
        attrs[kSecAttrLabel as String] = "Wisp subscription: \(subscription.name)"
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }

    private func subscriptionID(for url: String) -> String {
        SHA256.hash(data: Data(url.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    func delete(id: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
            kSecAttrAccessGroup as String: SharedConfig.keychainGroup,
        ]
        SecItemDelete(query as CFDictionary)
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
            case .storage: "Не удалось сохранить подписку в Keychain"
            }
        }
    }

    func rawUri(for id: String) -> String? {
        loadAll().first { $0.id == id }?.rawUri
    }

    func allRawUris() -> [String] {
        loadAll().map(\.rawUri)
    }
}
