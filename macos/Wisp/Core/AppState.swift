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
        reload()
        selectedId = SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.selectedConfigId)
        refreshPings()
        vpn.$state
            .filter { $0 == .off }
            .sink { [weak self] _ in self?.refreshPings() }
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
            .sink { [weak self] state in
                if state == .on {
                    self?.stats.start(secret: self?.vpn.clashAPIToken)
                    self?.verifyActiveConnection()
                    self?.startWatchdog()
                } else {
                    self?.stats.stop()
                    self?.watchdogTask?.cancel()
                    self?.watchdogTask = nil
                    self?.lastActiveTag = nil
                    self?.outageNotified = false
                }
            }
            .store(in: &cancellables)
        // Уведомляем только о фактической смене активной точки (поле `now`
        // группы): и когда sing-box переключился сам после ошибки дозвона,
        // и когда группу перепроверил наш watchdog. Первое значение после
        // подключения — базовая точка, о нём не сообщаем.
        stats.$activeTag
            .sink { [weak self] tag in
                guard let self else { return }
                guard self.vpn.state == .on, self.smartMode != .manual, let tag else { return }
                defer { self.lastActiveTag = tag }
                guard let previous = self.lastActiveTag, previous != tag else { return }
                guard self.failoverNotifications else { return }
                let name = self.configs.first { $0.id == tag }?.name ?? "другую точку"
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
        guard vpn.state == .off || vpn.state == .disconnecting else { return }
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
        guard smartMode != .manual else { return }
        let best = configs.max { left, right in
            (QualityHistoryStore.shared.score(for: left.id) ?? -Double.infinity)
                < (QualityHistoryStore.shared.score(for: right.id) ?? -Double.infinity)
        }
        if let best { selectedId = best.id }
    }

    // MARK: - Проверка, что точка реально пропускает трафик

    /// Сколько подряд автопереключений после нерабочей точки уже сделано.
    private var verifyAttempts = 0

    /// После подключения проверяем, что через туннель действительно ходит
    /// трафик. Точка может отвечать на TCP-пробы (и потому хорошо скориться),
    /// но не проксировать — такие серверы запоминаем сбоем в истории качества
    /// и в авторежимах сразу пробуем следующую лучшую точку.
    private func verifyActiveConnection() {
        let checkedId = selectedId
        Task { [weak self] in
            guard let self else { return }
            // Даём туннелю подняться и DNS/маршрутам примениться.
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, self.vpn.state == .on else { return }
            if await self.probeTunnel() {
                self.verifyAttempts = 0
                return
            }
            if let checkedId {
                QualityHistoryStore.shared.record([(id: checkedId, latencyMs: nil)])
            }
            guard self.smartMode != .manual else {
                self.showToast("Точка не пропускает трафик — попробуй другую")
                return
            }
            guard self.verifyAttempts < 2 else {
                self.verifyAttempts = 0
                self.showToast("Не нашёл рабочую точку автоматически — выбери вручную")
                return
            }
            self.verifyAttempts += 1
            let previous = self.selectedId
            self.chooseBestHistoricalPoint()
            guard let next = self.selectedId, next != previous else {
                self.showToast("Точка не работает, а других кандидатов нет")
                return
            }
            let nextName = self.selectedConfig?.name ?? "следующую"
            self.showToast("Точка не отвечает — переключаю на \(nextName)")
            self.vpn.disconnect()
            while !Task.isCancelled, self.vpn.state != .off {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled, self.vpn.state == .off else { return }
            await self.vpn.connect()
        }
    }

    /// Два запроса generate_204 через туннель с коротким таймаутом.
    private func probeTunnel() async -> Bool {
        guard let url = URL(string: "https://www.gstatic.com/generate_204") else { return false }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        for attempt in 0..<2 {
            if let (_, response) = try? await session.data(from: url),
               (response as? HTTPURLResponse)?.statusCode == 204 {
                return true
            }
            if attempt == 0 { try? await Task.sleep(for: .seconds(2)) }
        }
        return false
    }

    // MARK: - Watchdog: мгновенное переключение при молчаливой смерти точки

    /// Явный обрыв соединения sing-box обрабатывает сам: при ошибке дозвона
    /// активная точка сразу исключается и группа переключается без ожидания
    /// интервала. Но если точка принимает TCP и молча не проксирует трафик
    /// («чёрная дыра»), ошибки дозвона нет — без watchdog переключение ждало
    /// бы следующей фоновой пробы группы (30–60 с). Здесь мы сами проверяем
    /// туннель и при сбое форсируем внеочередной urltest всей группы.
    private var watchdogTask: Task<Void, Never>?
    private var watchdogBusy = false
    /// Чтобы тост «рабочая точка не найдена» не повторялся каждый цикл,
    /// показываем его один раз на непрерывную серию сбоев.
    private var outageNotified = false
    private var lastActiveTag: String?

    private func startWatchdog() {
        watchdogTask?.cancel()
        watchdogTask = Task { [weak self] in
            // Первые секунды туннель проверяет verifyActiveConnection.
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                guard let self, self.vpn.state == .on else { return }
                // В ручном режиме и с единственной точкой группы нет —
                // переключать нечего, поведение не меняем.
                if self.smartMode != .manual, self.configs.count > 1 {
                    await self.watchdogTick()
                }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func watchdogTick() async {
        guard !watchdogBusy else { return }
        if await probeTunnel() {
            outageNotified = false
            return
        }
        watchdogBusy = true
        defer { watchdogBusy = false }
        // Сбой записываем фактически активной точке, а не выбранной в UI.
        if let failed = stats.activeTag {
            QualityHistoryStore.shared.record([(id: failed, latencyMs: nil)])
        }
        _ = await stats.forceGroupRecheck()
        guard !Task.isCancelled, vpn.state == .on else { return }
        if await probeTunnel() {
            outageNotified = false
            return
        }
        if !outageNotified {
            outageNotified = true
            showToast("Туннель не пропускает трафик — рабочая точка не найдена")
        }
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
            let configs = try ConfigStore.shared.importUri(trimmed)
            reload()
            let loadedIDs = Set(self.configs.map(\.id))
            let importedIDs = Set(configs.map(\.id))
            guard !importedIDs.isEmpty, importedIDs.isSubset(of: loadedIDs) else {
                importError = "Точки разобраны, но не появились в хранилище. Проверь доступ к ~/Library/Application Support/Wisp/."
                return false
            }
            importError = nil
            showToast("Добавлено точек: \(configs.count) ✨")
            return true
        } catch {
            importError = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func addSubscription(url: String) async -> Bool {
        isRefreshingSubscriptions = true
        defer { isRefreshingSubscriptions = false }
        do {
            let subscription = try await ConfigStore.shared.refreshSubscription(url: url)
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
            showToast("Добавлено точек: \(count) ✨")
            return true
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
            _ = try await ConfigStore.shared.refreshSubscription(url: subscription.url)
            reload()
            importError = nil
            showToast("Подписка «\(subscription.name)» обновлена")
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

    /// Подписка удаляется целиком, вместе со всеми своими точками.
    func deleteSubscription(_ subscription: ConfigStore.StoredSubscription) {
        ConfigStore.shared.deleteSubscription(id: subscription.id)
        reload()
        showToast("Подписка «\(subscription.name)» удалена")
    }

    var selectedConfig: ConfigStore.StoredConfig? {
        configs.first { $0.id == selectedId }
    }
}
