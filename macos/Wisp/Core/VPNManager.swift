import Foundation

/// Управление VPN-туннелем через privileged helper (launchd daemon + sing-box CLI).
///
/// NetworkExtension не используется: системный PKG устанавливает root-owned
/// launchd helper, который запускает sing-box и его TUN-маршруты. Это позволяет
/// распространять исходники и ad-hoc сборки без покупки Apple Developer аккаунта.
///
/// Публичный API (state / connectedAt / connect / disconnect / toggle) не изменился
/// относительно NE-версии — UI не тронут.
@MainActor
final class VPNManager: ObservableObject {
    enum State: Equatable {
        case off
        case connecting
        case on
        case disconnecting
        case error(String)
    }

    static let shared = VPNManager()
    @Published private(set) var state: State = .off {
        didSet {
            if case .error = state { connectedAt = nil }
            if state == .off { connectedAt = nil }
        }
    }
    @Published private(set) var connectedAt: Date?
    private(set) var clashAPIToken: String?

    private let helper = HelperClient()
    private var pollTask: Task<Void, Never>?
    /// true, пока идёт connect/disconnect — поллер в это время состояние не трогает.
    private var busy = false

    private init() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self, !Task.isCancelled, !self.busy else { continue }
                await self.syncFromHelper()
            }
        }
    }

    deinit {
        pollTask?.cancel()
    }

    func connect() async {
        guard !busy else { return }
        let defaults = SharedConfig.sharedDefaults
        guard let configId = defaults.string(forKey: SharedConfig.DefaultsKey.selectedConfigId),
              ConfigStore.shared.rawUri(for: configId) != nil
        else {
            state = .error("Сначала добавь и выбери точку")
            return
        }
        busy = true
        defer { busy = false }
        state = .connecting
        do {
            try HelperInstaller.shared.ensureRegistered()
            let rawURIs = ConfigStore.shared.allRawUris()
            let mode = defaults.string(forKey: SharedConfig.DefaultsKey.smartMode) ?? "auto"
            let directDomains = (defaults.string(forKey: SharedConfig.DefaultsKey.directDomains) ?? "")
                .split(whereSeparator: \.isNewline).map(String.init)
            let proxyDomains = (defaults.string(forKey: SharedConfig.DefaultsKey.proxyDomains) ?? "")
                .split(whereSeparator: \.isNewline).map(String.init)
            let result = try await helper.start(
                rawURIs: rawURIs,
                selectedRawURI: ConfigStore.shared.rawUri(for: configId) ?? "",
                mode: mode,
                directDomains: directDomains,
                proxyDomains: proxyDomains
            )
            clashAPIToken = result.apiToken
            connectedAt = result.startedAt
            state = .on
        } catch {
            clashAPIToken = nil
            // Сбой старта тоже говорит о качестве точки — учитываем в истории.
            QualityHistoryStore.shared.record([(id: configId, latencyMs: nil)])
            state = .error(error.localizedDescription)
        }
    }

    func disconnect() {
        guard !busy else { return }
        busy = true
        state = .disconnecting
        Task {
            defer { self.busy = false }
            do {
                try await helper.stop()
            } catch {
                clashAPIToken = nil
                state = .error(error.localizedDescription)
                return
            }
            state = .off
            clashAPIToken = nil
        }
    }

    func toggle() async {
        switch state {
        case .on, .connecting: disconnect()
        case .off, .error: await connect()
        case .disconnecting: break
        }
    }

    /// Подтягивает состояние из helper'а: туннель мог остаться запущенным
    /// между запусками приложения или упасть сам.
    private func syncFromHelper() async {
        guard let status = try? await helper.status() else { return }
        switch (status.running, state) {
        case (true, .off), (true, .error):
            state = .on
            connectedAt = status.startedAt ?? Date()
            clashAPIToken = status.apiToken
        case (true, .on):
            if connectedAt == nil { connectedAt = status.startedAt }
            clashAPIToken = status.apiToken
        case (false, .on), (false, .connecting):
            clashAPIToken = nil
            if let lastError = status.lastError {
                state = .error(lastError)
            } else {
                state = .off
            }
        default:
            break
        }
    }
}
