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

    @Published var favorites = Set(UserDefaults.standard.stringArray(forKey: "favorites") ?? []) {
        didSet { UserDefaults.standard.set(Array(favorites), forKey: "favorites") }
    }
    @Published var pinned = Set(UserDefaults.standard.stringArray(forKey: "pinned") ?? []) {
        didSet { UserDefaults.standard.set(Array(pinned), forKey: "pinned") }
    }
    // Keep names saved in earlier builds.
    let aliases = UserDefaults.standard.dictionary(forKey: "subscriptionNames") as? [String: String] ?? [:]
    @Published private(set) var recent = UserDefaults.standard.stringArray(forKey: "recent") ?? []
    @Published var settingsRequested = false
    @Published var configs: [ConfigStore.StoredConfig] = []
    @Published var subscriptions: [ConfigStore.StoredSubscription] = []
    @Published var selectedId: String? {
        didSet {
            SharedConfig.sharedDefaults.set(selectedId, forKey: SharedConfig.DefaultsKey.selectedConfigId)
        }
    }
    @Published var importError: String? { didSet { if let importError { showToast(importError) } } }
    @Published private(set) var importWarning: String?
    @Published private(set) var toastMessage: String?
    @Published private(set) var isRefreshingSubscriptions = false
    @Published private(set) var isMeasuringPings = false
    @Published private(set) var isApplyingConnectionSettings = false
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
    /// отключается в разделе «Приложение» настроек.
    @Published var failoverNotifications: Bool {
        didSet { SharedConfig.sharedDefaults.set(failoverNotifications, forKey: SharedConfig.DefaultsKey.failoverNotifications) }
    }

    let vpn = VPNManager.shared
    let stats: ClashMonitor
    let engine: SmartEngine
    private var cancellables = Set<AnyCancellable>()

    init() {
        let stats = ClashMonitor()
        self.stats = stats
        engine = SmartEngine(stats: stats, history: .shared, networkKey: QualityHistoryStore.networkKey)
        smartMode = SmartMode(rawValue: SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.smartMode) ?? "") ?? .auto
        failoverNotifications = SharedConfig.sharedDefaults.object(forKey: SharedConfig.DefaultsKey.failoverNotifications) == nil
            ? true : SharedConfig.sharedDefaults.bool(forKey: SharedConfig.DefaultsKey.failoverNotifications)
        directDomainsText = SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.directDomains) ?? ""
        proxyDomainsText = SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.proxyDomains) ?? ""
        selectedId = SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.selectedConfigId)
        reload()
        // Пробрасываем изменения состояния VPN и статистики наружу: SwiftUI
        // перерисовывает ConnectView только по objectWillChange AppState, а без
        // этого тап по кнопке не обновлял UI до следующего внешнего события.
        vpn.$state
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        stats.objectWillChange.merge(with: engine.objectWillChange)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        vpn.$state
            .sink { [weak self] state in self?.updateMonitoring(for: state) }
            .store(in: &cancellables)
        Task { [weak self] in
            while !Task.isCancelled, self != nil {
                await self?.refreshSubscriptions(dueOnly: true)
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    @Published private(set) var selectionWarning: String?
    private var pendingSync = false
    private var preserveExit = false

    func reload() {
        let old = configs
        let saved = selectedConfig?.rawUri
        configs = ConfigStore.shared.loadAll()
        subscriptions = ConfigStore.shared.loadSubscriptions()
        if !configs.contains(where: { $0.id == selectedId }) {
            let equivalent = configs.first { $0.rawUri == saved }
            if smartMode == .manual && equivalent == nil {
                if selectedId != nil { selectionWarning = "Выбранная точка удалена. Выбери другую." }
                selectedId = nil
            } else {
                selectedId = equivalent?.id ?? configs.first?.id
            }
        }
        guard !old.isEmpty, Set(old.map(\.rawUri)) != Set(configs.map(\.rawUri)) else { return }
        pendingSync = true
        Task { await synchronizeProfiles() }
    }

    private var automaticPoints: [ConfigStore.StoredConfig] {
        configs.filter { !VPNManager.excludedFromAutomatic($0.name) }
    }

    private let noAutomaticPointsMessage = "На Mac точки LTE и России доступны только вручную. Выбери точку или добавь другую."

    private func synchronizeProfiles() async {
        while connectionIsChanging {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        guard pendingSync else { return }
        pendingSync = false
        guard vpn.state.canDisconnect else { return }
        guard !configs.isEmpty, smartMode != .manual || selectedConfig != nil else {
            vpn.disconnect()
            return
        }
        if smartMode != .manual && automaticPoints.isEmpty {
            vpn.disconnect()
            showToast(noAutomaticPointsMessage)
            return
        }
        let current = vpn.state == .on || vpn.sessionMode == nil ? activeConfig?.id : nil
        preserveExit = current != nil && smartMode != .manual
        isApplyingConnectionSettings = true
        defer {
            isApplyingConnectionSettings = false
            preserveExit = false
        }
        if !(await vpn.reconnect(rankedConfigId: current ?? rankedConfigId, profilesChanged: true)) {
            if vpn.state.canDisconnect { vpn.disconnect() }
            importError = "Не удалось обновить туннель. Проверь состояние VPN и подключись снова."
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        Task {
            try? await Task.sleep(for: .seconds(2))
            if toastMessage == message { toastMessage = nil }
        }
    }

    // MARK: - Проверка трафика

    private var healthTask: Task<Void, Never>?
    private var monitoredToken: String?
    private var lastActiveTag: String?

    @Published var switches = UserDefaults.standard.stringArray(forKey: "smartSwitches") ?? []
    @Published var choiceReason = ""

    private func noteActivePoint(_ tag: String?) {
        guard let tag else { return }
        if recent.first != tag {
            recent = Array(([tag] + recent.filter { $0 != tag }).prefix(10))
            UserDefaults.standard.set(recent, forKey: "recent")
        }
        defer { lastActiveTag = tag }
        guard lastActiveTag != tag else { return }
        choiceReason = engine.reason
        guard let previous = lastActiveTag else { return }
        let name = configs.first { $0.outboundTag == tag }?.name ?? "другую точку"
        let from = configs.first { $0.outboundTag == previous }?.name ?? "—"
        switches = Array((["\(Date().formatted()) · \(from) → \(name)"] + switches).prefix(5))
        UserDefaults.standard.set(switches, forKey: "smartSwitches")
        guard failoverNotifications else { return }
        showToast("Переключились на \(name)")
    }

    private func updateMonitoring(for state: VPNManager.State) {
        let token = state.canDisconnect ? vpn.clashAPIToken : nil
        guard token != monitoredToken else { return }
        pingTask?.cancel()
        healthTask?.cancel()
        healthTask = nil
        engine.reset()
        for (tag, date) in stats.checkedAt where date >= (measuredAt[tag] ?? .distantPast) {
            measuredAt[tag] = date
            measuredPings[tag] = stats.delays[tag]
        }
        stats.stop()
        lastActiveTag = nil
        monitoredToken = token
        guard let token else { return }

        let mode = vpn.sessionMode.flatMap(SmartMode.init(rawValue:)) ?? smartMode
        let keepCurrent = vpn.sessionMode == nil || preserveExit
        let interval: Duration = switch mode {
        case .auto: .seconds(10)
        case .speed: .seconds(8)
        case .stability, .manual: .seconds(20)
        }
        stats.start(secret: token)
        healthTask = Task { [weak self, engine] in
            if self?.vpn.sessionMode == nil, let route = await self?.stats.route(),
               let self, self.monitoredToken == token,
               Set(route.points) != Set((mode == .manual ? self.configs : self.automaticPoints).map(\.outboundTag)) {
                self.pendingSync = true
                Task { await self.synchronizeProfiles() }
                return
            }
            await engine.run(token: token, interval: interval, keepCurrent: keepCurrent, mode: mode.rawValue) { [weak self] healthy in
                guard let self, self.monitoredToken == token else { return }
                self.vpn.reportHealth(healthy, for: token)
                if healthy { self.noteActivePoint(self.stats.activeTag) }
            }
        }
    }

    @Published private var measuredPings: [String: Int] = [:]
    @Published private var measuredAt: [String: Date] = [:]
    func checkedAt(_ tag: String) -> Date? {
        let local = measuredAt[tag]
        return [local, stats.checkedAt[tag]].compactMap { $0 }.max()
    }


    var pings: [String: Int] {
        var values = measuredPings
        for (tag, date) in stats.checkedAt where date >= (measuredAt[tag] ?? .distantPast) {
            values[tag] = stats.delays[tag]
        }
        return values
    }

    private var pingTask: Task<Void, Never>?

    var canMeasurePings: Bool {
        guard !configs.isEmpty, !connectionIsChanging else { return false }
        switch vpn.state {
        case .off, .error: return vpn.clashAPIToken == nil
        case .on: return engine.phase == nil
        default: return false
        }
    }

    func togglePingMeasurement() {
        if let pingTask {
            pingTask.cancel()
            return
        }
        guard canMeasurePings else { return }
        pingTask = Task {
            defer { pingTask = nil }
            await refreshPings()
        }
    }

    private func refreshPings() async {
        guard canMeasurePings, !isMeasuringPings, !Task.isCancelled else { return }
        isMeasuringPings = true
        defer { isMeasuringPings = false }
        let token = vpn.clashAPIToken
        if token != nil, vpn.sessionMode == nil {
            // Legacy URL-test groups can react to an individual delay measurement by changing routes.
            guard let route = await stats.route(), !route.isLegacyAutomatic,
                  token == vpn.clashAPIToken, canMeasurePings else { return }
        }
        let scanNetwork = token == nil ? nil : QualityHistoryStore.networkKey()
        var delays = [String: Int]()
        var failed = Set<String>()
        var seen = Set<String>()
        let points = (smartMode == .manual ? configs : automaticPoints).filter { seen.insert($0.outboundTag).inserted }
        let parallelism = token == nil ? 8 : 2
        await SmartEngine.scan(points, limit: parallelism, valid: {
            token == self.vpn.clashAPIToken && self.canMeasurePings
        }, probe: { [stats] point in
            if token != nil { return await stats.probeOutbound(point.outboundTag) }
            if ["WireGuard", "Hysteria2", "TUIC"].contains(point.protocolLabel)
                || point.rawUri.lowercased().hasPrefix("naive+quic://") {
                return .unavailable
            }
            let delay = await LatencyProbe.measure(host: point.server, port: point.port)
            return delay.map(ClashMonitor.Probe.reachable) ?? .failed
        }) { point, result in
            let tag = point.outboundTag
            switch result {
            case .reachable(let delay):
                measuredPings[tag] = delay
                delays[tag] = delay
            case .failed:
                measuredPings[tag] = nil
                failed.insert(tag)
            case .unavailable: return
            }
            measuredAt[tag] = Date()
        }
        if let scanNetwork, !Task.isCancelled, token == vpn.clashAPIToken,
           scanNetwork == QualityHistoryStore.networkKey() {
            QualityHistoryStore.shared.recordBackgroundCheck(reachable: Set(delays.keys), failed: failed,
                                                             delays: delays, on: scanNetwork)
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
        importWarning = nil
        guard text.utf8.count <= 4 * 1024 * 1024 else {
            importError = "Импортируемые данные превышают лимит 4 МБ"
            return false
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            importError = "Скопируй ссылку у VPN-провайдера и повтори вставку."
            return false
        }
        if !trimmed.contains(where: \.isNewline), let url = URL(string: trimmed),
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
            showToast(warning ?? (addedCount > 0 ? "Добавлено точек: \(addedCount)" : "Эти точки уже в списке"))
            return true
        } catch {
            importError = error.localizedDescription + " Проверь, что ссылка скопирована полностью."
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
            showToast(subscription.importWarning ?? (isUpdate ? "Подписка обновлена · точек: \(count)" : "Добавлено точек: \(count)"))
            return true
        } catch is CancellationError {
            return false
        } catch {
            if let source = subscriptions.first(where: { $0.url == url }) {
                ConfigStore.shared.recordFailure(id: source.id, reason: error.localizedDescription)
                reload()
            }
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
            let updated = try await ConfigStore.shared.refreshSubscription(url: subscription.url, existingOnly: true)
            reload()
            importError = nil
            showToast(updated.importWarning ?? "Подписка «\(subscription.name)» обновлена")
        } catch {
            if subscriptions.contains(where: { $0.id == subscription.id }) {
                ConfigStore.shared.recordFailure(id: subscription.id, reason: error.localizedDescription)
                reload()
                importError = error.localizedDescription
            }
        }
    }

    func refreshSubscriptions(dueOnly: Bool = false) async {
        guard !isRefreshingSubscriptions else { return }
        let sources = subscriptions.filter { !dueOnly || $0.nextRefresh <= Date() }
        guard !sources.isEmpty else { return }

        isRefreshingSubscriptions = true
        defer { isRefreshingSubscriptions = false }
        var failures: [String] = []
        for source in sources {
            guard subscriptions.contains(where: { $0.id == source.id }) else { continue }
            do {
                let updated = try await ConfigStore.shared.refreshSubscription(url: source.url, existingOnly: true)
                if let warning = updated.importWarning { failures.append(warning) }
                reload()
            } catch {
                if subscriptions.contains(where: { $0.id == source.id }) {
                    ConfigStore.shared.recordFailure(id: source.id, reason: error.localizedDescription)
                    failures.append("\(source.name): \(error.localizedDescription)")
                }
            }
        }
        reload()
        if !dueOnly { importError = failures.isEmpty ? nil : failures.joined(separator: "\n") }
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
        guard !isApplyingConnectionSettings else { return false }
        return switch vpn.state {
        case .connecting, .disconnecting: false
        case .off, .error: smartMode == .manual ? selectedConfig != nil : !configs.isEmpty
        case .verifying, .on, .degraded: true
        }
    }

    private var connectionIsChanging: Bool {
        isApplyingConnectionSettings || vpn.state == .connecting || vpn.state == .disconnecting
    }

    var canChangeConnectionSettings: Bool { !connectionIsChanging }

    func applyRouting(_ policy: RoutingPolicy) async -> Bool {
        guard canChangeConnectionSettings else { return false }
        let defaults = SharedConfig.sharedDefaults
        let oldMode = defaults.string(forKey: SharedConfig.DefaultsKey.routingMode)
        let oldLAN = defaults.bool(forKey: SharedConfig.DefaultsKey.allowLAN)
        let oldDirect = directDomainsText
        let oldProxy = proxyDomainsText
        defaults.set(policy.mode, forKey: SharedConfig.DefaultsKey.routingMode)
        defaults.set(policy.allowLan, forKey: SharedConfig.DefaultsKey.allowLAN)
        directDomainsText = policy.directDomains.joined(separator: "\n")
        proxyDomainsText = policy.proxyDomains.joined(separator: "\n")
        if vpn.state.canDisconnect, !(await applyConnectionSettings()) {
            defaults.set(oldMode, forKey: SharedConfig.DefaultsKey.routingMode)
            defaults.set(oldLAN, forKey: SharedConfig.DefaultsKey.allowLAN)
            directDomainsText = oldDirect
            proxyDomainsText = oldProxy
            return false
        }
        return true
    }

    func connectManually(_ id: String) async {
        guard canChangeConnectionSettings, configs.contains(where: { $0.id == id }) else { return }
        let previous = selectedId
        await selectPoint(id)
        if smartMode != .manual {
            await changeMode(.manual)
            if smartMode != .manual { selectedId = previous; return }
        }
        if !vpn.state.canDisconnect, selectedId == id { await toggleConnection() }
    }

    func selectPoint(_ id: String) async {
        guard canChangeConnectionSettings, configs.contains(where: { $0.id == id }) else { return }
        let previous = selectedId
        selectionWarning = nil
        selectedId = id
        guard smartMode == .manual, vpn.state.canDisconnect, activeConfig?.id != id else { return }
        if !(await applyConnectionSettings()) {
            selectedId = previous
            reload()
        }
    }

    func changeMode(_ mode: SmartMode) async {
        guard canChangeConnectionSettings, mode != smartMode else { return }
        if mode != .manual && !configs.isEmpty && automaticPoints.isEmpty {
            showToast(noAutomaticPointsMessage)
            return
        }
        let previous = smartMode
        if mode == .manual && selectedConfig == nil && vpn.state.canDisconnect {
            showToast("Сначала выбери точку")
            return
        }
        if mode != .manual {
            selectionWarning = nil
            if selectedConfig == nil { selectedId = configs.first?.id }
        }
        smartMode = mode
        if vpn.state.canDisconnect, !(await applyConnectionSettings()) { smartMode = previous }
    }

    private func applyConnectionSettings() async -> Bool {
        isApplyingConnectionSettings = true
        defer { isApplyingConnectionSettings = false }
        let applied = await vpn.reconnect(rankedConfigId: rankedConfigId)
        if !applied { showToast("Не удалось применить настройки VPN") }
        return applied
    }

    private var rankedConfigId: String? {
        guard smartMode != .manual else { return nil }
        let first = QualityHistoryStore.shared.ordered(
            automaticPoints.map(\.outboundTag), on: QualityHistoryStore.networkKey(),
            mode: smartMode.rawValue, preferred: UserDefaults.standard.string(forKey: "autoPreferred")
        ).first
        return configs.first { $0.outboundTag == first }?.id
    }

    func toggleConnection() async {
        guard canToggleConnection else { return }
        if !vpn.state.canDisconnect && smartMode != .manual && automaticPoints.isEmpty {
            showToast(noAutomaticPointsMessage)
            return
        }
        await vpn.toggle(rankedConfigId: vpn.state.canDisconnect ? nil : rankedConfigId)
    }

    var selectedConfig: ConfigStore.StoredConfig? {
        configs.first { $0.id == selectedId }
    }

    var activeConfig: ConfigStore.StoredConfig? {
        guard let tag = stats.activeTag else { return nil }
        return configs.first { $0.outboundTag == tag }
    }
}
