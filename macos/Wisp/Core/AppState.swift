import AppKit
import Foundation
import SwiftUI

/// Состояние приложения: точки, выбор, импорт.
@MainActor
final class AppState: ObservableObject {
    enum SmartMode: String, CaseIterable, Identifiable {
        case auto, speed, stability, manual
        var id: String { rawValue }
        var title: String {
            switch self {
            case .auto: "Авто"
            case .speed: "Скорость"
            case .stability: "Стабильность"
            case .manual: "Вручную"
            }
        }
    }

    @Published var configs: [ConfigStore.StoredConfig] = []
    @Published var subscriptions: [ConfigStore.StoredSubscription] = []
    @Published var selectedId: String? {
        didSet {
            SharedConfig.sharedDefaults.set(selectedId, forKey: SharedConfig.DefaultsKey.selectedConfigId)
        }
    }
    @Published var importError: String?
    @Published var didImport = false
    @Published private(set) var isRefreshingSubscriptions = false
    @Published var smartMode: SmartMode {
        didSet { SharedConfig.sharedDefaults.set(smartMode.rawValue, forKey: SharedConfig.DefaultsKey.smartMode) }
    }
    @Published var directDomainsText = "" {
        didSet { SharedConfig.sharedDefaults.set(directDomainsText, forKey: SharedConfig.DefaultsKey.directDomains) }
    }
    @Published var proxyDomainsText = "" {
        didSet { SharedConfig.sharedDefaults.set(proxyDomainsText, forKey: SharedConfig.DefaultsKey.proxyDomains) }
    }

    let vpn = VPNManager.shared

    init() {
        smartMode = SmartMode(rawValue: SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.smartMode) ?? "") ?? .auto
        directDomainsText = SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.directDomains) ?? ""
        proxyDomainsText = SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.proxyDomains) ?? ""
        reload()
        selectedId = SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.selectedConfigId)
        Task { await refreshSubscriptions() }
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(12 * 60 * 60))
                guard !Task.isCancelled else { return }
                await self?.refreshSubscriptions()
            }
        }
    }

    func reload() {
        configs = ConfigStore.shared.loadAll()
        subscriptions = ConfigStore.shared.loadSubscriptions()
        if let sel = selectedId, !configs.contains(where: { $0.id == sel }) {
            selectedId = configs.first?.id
        }
        if selectedId == nil {
            selectedId = configs.first?.id
        }
    }

    func importFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            importError = "Буфер пуст — скопируй ссылку или подписку"
            return
        }
        importText(text)
    }

    func importText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed),
           url.scheme?.lowercased() == "https",
           url.host != nil {
            Task { await addSubscription(url: trimmed) }
            return
        }

        do {
            _ = try ConfigStore.shared.importUri(trimmed)
            importError = nil
            didImport = true
            reload()
        } catch {
            importError = "Не понял формат. Кинь vless://, vmess://, trojan://, ss://, hy2://, tuic:// или подписку"
        }
    }

    func addSubscription(url: String) async {
        isRefreshingSubscriptions = true
        defer { isRefreshingSubscriptions = false }
        do {
            _ = try await ConfigStore.shared.refreshSubscription(url: url)
            importError = nil
            didImport = true
            reload()
        } catch {
            importError = error.localizedDescription
        }
    }

    func refreshSubscriptions() async {
        guard !isRefreshingSubscriptions else { return }
        let sources = ConfigStore.shared.loadSubscriptions()
        guard !sources.isEmpty else { return }

        isRefreshingSubscriptions = true
        defer { isRefreshingSubscriptions = false }
        var failures: [String] = []
        for source in sources {
            do {
                _ = try await ConfigStore.shared.refreshSubscription(url: source.url)
            } catch {
                failures.append("\(source.name): \(error.localizedDescription)")
            }
        }
        reload()
        importError = failures.isEmpty ? nil : failures.joined(separator: "\n")
    }

    func delete(_ config: ConfigStore.StoredConfig) {
        ConfigStore.shared.delete(id: config.id)
        reload()
    }

    var selectedConfig: ConfigStore.StoredConfig? {
        configs.first { $0.id == selectedId }
    }
}
