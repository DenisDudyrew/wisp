import Combine
import Foundation

/// Управление VPN-туннелем через privileged helper (launchd daemon + sing-box CLI).
///
/// NetworkExtension не используется: системный PKG устанавливает root-owned
/// launchd helper, который запускает sing-box и его TUN-маршруты. Это позволяет
/// распространять исходники и ad-hoc сборки без покупки Apple Developer аккаунта.
@MainActor
final class VPNManager: ObservableObject {
    enum State: Equatable {
        case off
        case connecting
        case verifying
        case on
        case degraded(String)
        case disconnecting
        case error(String)

        var canDisconnect: Bool {
            switch self {
            case .verifying, .on, .degraded: true
            default: false
            }
        }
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
    // Discard a poll reply that was requested before a start/stop operation.
    private var operation = UUID()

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
        operation = UUID()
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
            verifySession(startedAt: result.startedAt, token: result.apiToken)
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
        operation = UUID()
        state = .disconnecting
        Task {
            defer { self.busy = false }
            do {
                try await helper.stop()
            } catch {
                state = clashAPIToken == nil ? .error(error.localizedDescription) : .degraded(error.localizedDescription)
                return
            }
            state = .off
            clashAPIToken = nil
        }
    }

    func toggle() async {
        switch state {
        case .verifying, .on, .degraded: disconnect()
        case .off, .error: await connect()
        case .connecting, .disconnecting: break
        }
    }

    func reportHealth(_ healthy: Bool, for token: String, searchingForPoint: Bool = false) {
        guard clashAPIToken == token, state.canDisconnect else { return }
        let message = searchingForPoint
            ? "Проверка трафика не прошла. Ищу рабочую точку…"
            : "Туннель запущен, но проверка трафика не прошла"
        let next: State = healthy ? .on : .degraded(message)
        if next != state { state = next }
    }

    private func verifySession(startedAt: Date, token: String) {
        clashAPIToken = token
        connectedAt = startedAt
        state = .verifying
    }

    /// Подтягивает состояние из helper'а: туннель мог остаться запущенным
    /// между запусками приложения или упасть сам.
    private func syncFromHelper() async {
        let requestedDuring = operation
        guard let status = try? await helper.status(),
              !busy, operation == requestedDuring else { return }
        if status.running, let token = status.apiToken {
            if !state.canDisconnect || clashAPIToken != token {
                verifySession(startedAt: status.startedAt ?? Date(), token: token)
            }
        } else if !status.running, state.canDisconnect {
            clashAPIToken = nil
            if let lastError = status.lastError {
                state = .error(lastError)
            } else {
                state = .off
            }
        }
    }
}
