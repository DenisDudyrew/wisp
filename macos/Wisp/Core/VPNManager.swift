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
    private(set) var sessionMode: String?

    private let helper = HelperClient()
    private struct ConnectionSettings {
        let rawURIs: [String]
        let selectedURI: String
        let mode: String
        let routingMode: String
        let allowLAN: Bool
        let directDomains: [String]
        let proxyDomains: [String]
    }

    private var appliedSettings: ConnectionSettings?
    private var pollTask: Task<Void, Never>?
    /// true, пока идёт connect/disconnect — поллер в это время состояние не трогает.
    private var busy = false
    private var shuttingDown = false

    func shutdown() async {
        guard !shuttingDown else { return }
        shuttingDown = true
        pollTask?.cancel()
        operation = UUID()
        // Allow an in-flight start to finish. The helper also watches for client exit.
        let deadline = ContinuousClock.now + .seconds(5)
        while busy && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard state != .off else { return }
        state = .disconnecting
        do {
            try await helper.stop()
            clearSession()
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    private func clearSession() {
        state = .off
        clashAPIToken = nil
        sessionMode = nil
        appliedSettings = nil
    }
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

    nonisolated static func mobileOnly(_ name: String) -> Bool {
        name.range(of: #"(?i)(?<!\p{L})LTE(?!\p{L})"#, options: .regularExpression) != nil
    }

    nonisolated static func excludedFromAutomatic(_ name: String) -> Bool {
        if mobileOnly(name) { return true }
        let flag = name.unicodeScalars.filter { (0x1F1E6...0x1F1FF).contains($0.value) }.prefix(2)
        if flag.count == 2 { return flag.elementsEqual("🇷🇺".unicodeScalars) }
        return name.range(of: #"(?i)(?<!\p{L})(?:Россия|РФ|Russia|Russian Federation|RU|RUS)(?!\p{L})"#,
                          options: .regularExpression) != nil
    }

    private func connectionSettings(rankedConfigId: String?) -> ConnectionSettings? {
        let defaults = SharedConfig.sharedDefaults
        let mode = defaults.string(forKey: SharedConfig.DefaultsKey.smartMode) ?? "auto"
        let savedId = defaults.string(forKey: SharedConfig.DefaultsKey.selectedConfigId)
        let points = ConfigStore.shared.loadAll().filter { mode == "manual" || !Self.excludedFromAutomatic($0.name) }
        let requested = mode == "manual" ? savedId : rankedConfigId ?? savedId
        guard let selectedURI = (points.first { $0.id == requested } ?? (mode == "manual" ? nil : points.first))?.rawUri else {
            return nil
        }
        return ConnectionSettings(
            rawURIs: points.map(\.rawUri),
            selectedURI: selectedURI,
            mode: mode,
            // Legacy custom lists remain active. Empty custom lists route everything via VPN.
            routingMode: defaults.string(forKey: SharedConfig.DefaultsKey.routingMode) ?? "custom",
            allowLAN: defaults.bool(forKey: SharedConfig.DefaultsKey.allowLAN),
            directDomains: (defaults.string(forKey: SharedConfig.DefaultsKey.directDomains) ?? "")
                .split(whereSeparator: \.isNewline).map(String.init),
            proxyDomains: (defaults.string(forKey: SharedConfig.DefaultsKey.proxyDomains) ?? "")
                .split(whereSeparator: \.isNewline).map(String.init)
        )
    }

    func connect(rankedConfigId: String? = nil) async {
        guard !shuttingDown, !busy else { return }
        guard let settings = connectionSettings(rankedConfigId: rankedConfigId) else {
            state = .error("Сначала добавь и выбери точку")
            return
        }
        busy = true
        operation = UUID()
        defer { busy = false }
        state = .connecting
        do {
            try await HelperInstaller.shared.ensureRegistered()
            try await start(settings)
        } catch {
            clashAPIToken = nil
            state = .error(error.localizedDescription)
        }
    }

    func reconnect(rankedConfigId: String?, profilesChanged: Bool = false) async -> Bool {
        guard !shuttingDown, !busy, state.canDisconnect,
              let settings = connectionSettings(rankedConfigId: rankedConfigId) else { return false }
        let previous = profilesChanged ? nil : appliedSettings
        busy = true
        operation = UUID()
        defer { busy = false }
        state = .connecting
        do {
            try await helper.stop()
        } catch {
            state = .degraded(error.localizedDescription)
            return false
        }

        clashAPIToken = nil
        sessionMode = nil
        appliedSettings = nil
        do {
            try await start(settings)
            return true
        } catch {
            let message = error.localizedDescription
            if let previous {
                do {
                    try await start(previous)
                    return false
                } catch {
                    state = .error("Не удалось восстановить VPN: \(error.localizedDescription)")
                    return false
                }
            }
            state = .error(message)
            return false
        }
    }

    private func start(_ settings: ConnectionSettings) async throws {
        guard !shuttingDown else { throw CancellationError() }
        let result = try await helper.start(
            rawURIs: settings.rawURIs,
            selectedRawURI: settings.selectedURI,
            mode: settings.mode,
            directDomains: settings.directDomains,
            proxyDomains: settings.proxyDomains,
            routingMode: settings.routingMode,
            allowLAN: settings.allowLAN
        )
        appliedSettings = settings
        sessionMode = settings.mode
        verifySession(startedAt: result.startedAt, token: result.apiToken)
    }

    func disconnect() {
        guard !shuttingDown, !busy else { return }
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
            clearSession()
        }
    }

    func toggle(rankedConfigId: String? = nil) async {
        switch state {
        case .verifying, .on, .degraded: disconnect()
        case .off, .error: await connect(rankedConfigId: rankedConfigId)
        case .connecting, .disconnecting: break
        }
    }

    func reportHealth(_ healthy: Bool, for token: String) {
        guard clashAPIToken == token, state.canDisconnect else { return }
        let next: State = healthy ? .on : .degraded("Туннель запущен, но проверка трафика не прошла")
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
                sessionMode = nil
                appliedSettings = nil
                verifySession(startedAt: status.startedAt ?? Date(), token: token)
            }
        } else if !status.running, state.canDisconnect {
            clashAPIToken = nil
            sessionMode = nil
            appliedSettings = nil
            if let lastError = status.lastError {
                state = .error(lastError)
            } else {
                state = .off
            }
        }
    }
}
