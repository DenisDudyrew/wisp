import Foundation

/// Управление VPN-туннелем через privileged helper (launchd daemon + sing-box CLI).
///
/// NetworkExtension осознанно не используется: entitlement packet-tunnel-provider
/// требует платный Apple Developer Program и provisioning profile, что несовместимо
/// с опенсорс-раздачей ad-hoc DMG. Вместо этого — подход Clash Verge / v2rayN:
/// root-daemon запускает sing-box, который сам поднимает utun и маршруты (auto_route).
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
            let configJSON = try buildSmartConfig(selectedConfigId: configId)
            connectedAt = try await helper.start(configJSON: configJSON)
            state = .on
        } catch {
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
                state = .error(error.localizedDescription)
                return
            }
            state = .off
        }
    }

    func toggle() async {
        switch state {
        case .on, .connecting: disconnect()
        case .off, .error: await connect()
        case .disconnecting: break
        }
    }

    /// Конфиг sing-box: urltest-группа по всем точкам в авто-режимах,
    /// либо выбранная точка в ручном. Та же логика, что была в PacketTunnelProvider.
    private func buildSmartConfig(selectedConfigId: String) throws -> String {
        let defaults = SharedConfig.sharedDefaults
        guard let rawUri = ConfigStore.shared.rawUri(for: selectedConfigId) else {
            throw NSError(domain: "Wisp", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Сначала добавь и выбери точку",
            ])
        }
        let mode = defaults.string(forKey: SharedConfig.DefaultsKey.smartMode) ?? "auto"
        let directDomains = (defaults.string(forKey: SharedConfig.DefaultsKey.directDomains) ?? "")
            .split(whereSeparator: \.isNewline).map(String.init)
        let proxyDomains = (defaults.string(forKey: SharedConfig.DefaultsKey.proxyDomains) ?? "")
            .split(whereSeparator: \.isNewline).map(String.init)
        return try singboxSmartConfig(
            rawUris: ConfigStore.shared.allRawUris(),
            selectedRawUri: rawUri,
            mode: mode,
            directDomains: directDomains,
            proxyDomains: proxyDomains,
            // sing-box requires a numbered utun interface name on macOS.
            tunName: "utun9"
        )
    }

    /// Подтягивает состояние из helper'а: туннель мог остаться запущенным
    /// между запусками приложения или упасть сам.
    private func syncFromHelper() async {
        guard let status = try? await helper.status() else { return }
        switch (status.running, state) {
        case (true, .off), (true, .error):
            state = .on
            connectedAt = status.startedAt ?? Date()
        case (true, .on):
            if connectedAt == nil { connectedAt = status.startedAt }
        case (false, .on), (false, .connecting):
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
