import AppKit
import Combine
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
    @Published private(set) var importWarning: String?
    @Published private(set) var toastMessage: String?
    @Published private(set) var pings: [String: Int] = [:]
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
    /// Тост о фактической смене активной точки. Включён по умолчанию,
    /// отключается в настройках рядом с режимами выбора.
    @Published var failoverNotifications: Bool {
        didSet { SharedConfig.sharedDefaults.set(failoverNotifications, forKey: SharedConfig.DefaultsKey.failoverNotifications) }
    }

    let vpn = VPNManager.shared
    let stats = ClashMonitor()
    private var cancellables = Set<AnyCancellable>()

    init() {
        smartMode = SmartMode(rawValue: SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.smartMode) ?? "") ?? .auto
        failoverNotifications = SharedConfig.sharedDefaults.object(forKey: SharedConfig.DefaultsKey.failoverNotifications) == nil
            ? true : SharedConfig.sharedDefaults.bool(forKey: SharedConfig.DefaultsKey.failoverNotifications)
        directDomainsText = SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.directDomains) ?? ""
        proxyDomainsText = SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.proxyDomains) ?? ""
        selectedId = SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.selectedConfigId)
        reload()
        vpn.$state
            .dropFirst()
            .filter { $0 == .off }
            .sink { [weak self] _ in Task { self?.refreshPings() } }
            .store(in: &cancellables)
        // Пробрасываем изменения состояния VPN и статистики наружу: SwiftUI
        // перерисовывает ConnectView только по objectWillChange AppState, а без
        // этого тап по кнопке не обновлял UI до следующего внешнего события.
        vpn.$state
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        stats.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        vpn.$state
            .sink { [weak self] state in self?.updateMonitoring(for: state) }
            .store(in: &cancellables)
        // Уведомляем только о фактической смене активной точки (поле `now`
        // группы): и когда sing-box переключился сам после ошибки дозвона,
        // и когда группу перепроверил наш watchdog. Первое значение после
        // подключения — базовая точка, о нём не сообщаем.
        stats.$activeTag
            .sink { [weak self] tag in
                guard let self else { return }
                guard self.vpn.state == .on, let tag else { return }
                defer { self.lastActiveTag = tag }
                guard let previous = self.lastActiveTag, previous != tag else { return }
                guard self.failoverNotifications else { return }
                let name = self.configs.first { $0.outboundTag == tag }?.name ?? "другую точку"
                self.showToast("Переключились на \(name)")
            }
            .store(in: &cancellables)
        Task { await refreshSubscriptions() }
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(12 * 60 * 60))
                guard !Task.isCancelled else { return }
                await self?.refreshSubscriptions()
            }
        }
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, let self, self.vpn.state == .off else { continue }
                self.refreshPings()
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
        refreshPings()
    }

    func showToast(_ message: String) {
        toastMessage = message
        Task {
            try? await Task.sleep(for: .seconds(2))
            if toastMessage == message { toastMessage = nil }
        }
    }

    /// Прямые TCP-пробы всех точек. Пока туннель поднят, не запускаем:
    /// измерения ушли бы в VPN и показали бы путь через прокси, а не до сервера.
    func refreshPings() {
        let targets = configs
        guard !targets.isEmpty else {
            pings = [:]
            return
        }
        guard vpn.state == .off else { return }
        Task {
            let measured = await withTaskGroup(of: (id: String, latencyMs: Int?).self) { group in
                for cfg in targets {
                    group.addTask {
                        (id: cfg.id, latencyMs: await LatencyProbe.measure(host: cfg.server, port: cfg.port))
                    }
                }
                var result: [(id: String, latencyMs: Int?)] = []
                for await (id, ms) in group {
                    result.append((id: id, latencyMs: ms))
                }
                return result
            }
            pings = Dictionary(uniqueKeysWithValues: measured.compactMap { sample in
                sample.latencyMs.map { (sample.id, $0) }
            })
            QualityHistoryStore.shared.record(measured)
            chooseBestHistoricalPoint()
        }
    }

    private func chooseBestHistoricalPoint() {
        guard vpn.state == .off, smartMode != .manual else { return }
        let best = configs.max { left, right in
            (QualityHistoryStore.shared.score(for: left.id) ?? -Double.infinity)
                < (QualityHistoryStore.shared.score(for: right.id) ?? -Double.infinity)
        }
        if let best { selectedId = best.id }
    }

    // MARK: - Проверка трафика

    private var healthTask: Task<Void, Never>?
    private var monitoredToken: String?
    private var lastActiveTag: String?

    private func updateMonitoring(for state: VPNManager.State) {
        let token = state.canDisconnect ? vpn.clashAPIToken : nil
        guard token != monitoredToken else { return }
        healthTask?.cancel()
        healthTask = nil
        stats.stop()
        lastActiveTag = nil
        monitoredToken = token
        guard let token else { return }
        stats.start(secret: token)

        healthTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            while !Task.isCancelled {
                guard let self, self.monitoredToken == token else { return }
                guard let health = await self.checkTunnelHealth(token: token) else { return }
                let interval = health.healthy ? (health.automatic ? 10 : 20) : 5
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func checkTunnelHealth(token: String) async -> ClashMonitor.TunnelHealth? {
        let health = await stats.verifyTunnel(
            probeSystemTraffic: Self.probeSystemTraffic,
            onOutboundFailure: { tag in
                if let failed = self.configs.first(where: { $0.outboundTag == tag }) {
                    QualityHistoryStore.shared.record([(id: failed.id, latencyMs: nil)])
                }
            },
            onSearching: {
                vpn.reportHealth(false, for: token, searchingForPoint: true)
            }
        )
        guard let health, !Task.isCancelled, monitoredToken == token else { return nil }
        vpn.reportHealth(health.healthy, for: token, searchingForPoint: health.searching)
        return health
    }

    private static func probeSystemTraffic() async -> Bool {
        guard let url = URL(string: "https://www.gstatic.com/generate_204") else { return false }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 8
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        guard let (_, response) = try? await session.data(from: url), response.url == url else {
            return false
        }
        return (response as? HTTPURLResponse)?.statusCode == 204
    }

    func importFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            importError = "Буфер пуст — скопируй ссылку или подписку"
            return
        }
        Task { _ = await importText(text) }
    }

    @discardableResult
    func importText(_ text: String) async -> Bool {
        importWarning = nil
        guard text.utf8.count <= 4 * 1024 * 1024 else {
            importError = "Импортируемые данные превышают лимит 4 МБ"
            return false
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed),
           url.scheme?.lowercased() == "https",
           url.host != nil {
            // HTTPS-прокси с авторизацией — точка, а не подписка. Для ссылки
            // без логина явный порт и #имя тоже однозначно обозначают точку.
            let isProxy = url.user != nil || (url.port != nil && url.fragment != nil)
            if !isProxy {
                return await addSubscription(url: trimmed)
            }
        }

        do {
            let (configs, addedCount, warning) = try ConfigStore.shared.importUri(trimmed)
            reload()
            let loadedIDs = Set(self.configs.map(\.id))
            let importedIDs = Set(configs.map(\.id))
            guard !importedIDs.isEmpty, importedIDs.isSubset(of: loadedIDs) else {
                importError = "Точки разобраны, но не появились в хранилище. Проверь доступ к ~/Library/Application Support/Wisp/."
                return false
            }
            importError = nil
            importWarning = warning
            showToast(addedCount > 0 ? "Добавлено точек: \(addedCount)" : "Эти точки уже в списке")
            return true
        } catch {
            importError = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func addSubscription(url: String) async -> Bool {
        guard !isRefreshingSubscriptions else { return false }
        let isUpdate = subscriptions.contains { $0.url == url }
        importWarning = nil
        isRefreshingSubscriptions = true
        defer { isRefreshingSubscriptions = false }
        do {
            let subscription = try await ConfigStore.shared.refreshSubscription(url: url, existingOnly: isUpdate)
            reload()
            let count = subscription.configIds.count
            guard count > 0 else {
                importError = "Подписка обновилась, но не содержит поддерживаемых точек"
                return false
            }
            let loadedIDs = Set(configs.map(\.id))
            guard Set(subscription.configIds).isSubset(of: loadedIDs) else {
                importError = "Подписка разобрана, но точки не появились в хранилище. Проверь доступ к ~/Library/Application Support/Wisp/."
                return false
            }
            importError = nil
            showToast(isUpdate ? "Подписка обновлена · точек: \(count)" : "Добавлено точек: \(count)")
            return true
        } catch is CancellationError {
            return false
        } catch {
            importError = error.localizedDescription
            return false
        }
    }

    /// Обновление одной подписки из её карточки в списке точек.
    func refreshSubscription(_ subscription: ConfigStore.StoredSubscription) async {
        guard !isRefreshingSubscriptions else { return }
        isRefreshingSubscriptions = true
        defer { isRefreshingSubscriptions = false }
        do {
            _ = try await ConfigStore.shared.refreshSubscription(url: subscription.url, existingOnly: true)
            reload()
            importError = nil
            showToast("Подписка «\(subscription.name)» обновлена")
        } catch {
            if subscriptions.contains(where: { $0.id == subscription.id }) {
                importError = error.localizedDescription
            }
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
            guard subscriptions.contains(where: { $0.id == source.id }) else { continue }
            do {
                _ = try await ConfigStore.shared.refreshSubscription(url: source.url, existingOnly: true)
            } catch {
                if subscriptions.contains(where: { $0.id == source.id }) {
                    failures.append("\(source.name): \(error.localizedDescription)")
                }
            }
        }
        reload()
        importError = failures.isEmpty ? nil : failures.joined(separator: "\n")
    }

    func delete(_ config: ConfigStore.StoredConfig) {
        ConfigStore.shared.delete(id: config.id)
        reload()
    }

    /// Подписка удаляется целиком, вместе со всеми своими точками.
    func deleteSubscription(_ subscription: ConfigStore.StoredSubscription) {
        do {
            try ConfigStore.shared.deleteSubscription(id: subscription.id)
            reload()
            showToast("Подписка «\(subscription.name)» удалена")
        } catch {
            importError = error.localizedDescription
        }
    }

    var canToggleConnection: Bool {
        switch vpn.state {
        case .connecting, .disconnecting: false
        case .off, .error: selectedConfig != nil
        case .verifying, .on, .degraded: true
        }
    }

    var connectionSettingsApplyOnReconnect: Bool {
        vpn.state.canDisconnect || vpn.state == .connecting || vpn.state == .disconnecting
    }

    func toggleConnection() async {
        guard canToggleConnection else { return }
        await vpn.toggle()
    }

    var selectedConfig: ConfigStore.StoredConfig? {
        configs.first { $0.id == selectedId }
    }

    var activeConfig: ConfigStore.StoredConfig? {
        guard let tag = stats.activeTag else { return nil }
        return configs.first { $0.outboundTag == tag }
    }
}
