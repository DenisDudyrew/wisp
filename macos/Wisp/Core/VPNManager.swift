import Foundation
import NetworkExtension

/// Управление NETunnelProviderManager: регистрация, запуск/остановка, статус.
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

    private var manager: NETunnelProviderManager?
    private var statusObserver: NSObjectProtocol?

    private init() {
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let session = note.object as? NETunnelProviderSession else { return }
            Task { @MainActor in self?.syncState(session.status, session: session) }
        }
        Task { await loadManager() }
    }

    deinit {
        if let statusObserver {
            NotificationCenter.default.removeObserver(statusObserver)
        }
    }

    func loadManager() async {
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            manager = managers.first
            if let session = manager?.connection as? NETunnelProviderSession {
                syncState(session.status, session: session)
            }
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    /// Зарегистрировать/обновить конфигурацию туннеля и сохранить в системе.
    private func prepareManager() async throws -> NETunnelProviderManager {
        let mgr = manager ?? NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = SharedConfig.tunnelBundleId
        proto.serverAddress = "wisp" // формальность для UI системы
        mgr.protocolConfiguration = proto
        mgr.localizedDescription = "Wisp"
        mgr.isEnabled = true
        try await mgr.saveToPreferences()
        try await mgr.loadFromPreferences()
        manager = mgr
        return mgr
    }

    func connect() async {
        let defaults = SharedConfig.sharedDefaults
        guard let configId = defaults.string(forKey: SharedConfig.DefaultsKey.selectedConfigId),
              ConfigStore.shared.rawUri(for: configId) != nil
        else {
            state = .error("Сначала добавь и выбери точку")
            return
        }
        do {
            let mgr = try await prepareManager()
            state = .connecting
            guard let session = mgr.connection as? NETunnelProviderSession else {
                throw NSError(domain: "Wisp", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Не удалось создать VPN-сессию",
                ])
            }
            try session.startTunnel(options: [
                "configId": configId as NSString,
            ])
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    func disconnect() {
        state = .disconnecting
        manager?.connection.stopVPNTunnel()
    }

    func toggle() async {
        switch state {
        case .on, .connecting: disconnect()
        case .off, .error: await connect()
        case .disconnecting: break
        }
    }

    private func syncState(_ status: NEVPNStatus, session: NETunnelProviderSession? = nil) {
        switch status {
        case .connected:
            state = .on
            if let session {
                connectedAt = session.connectedDate
            }
        case .connecting, .reasserting: state = .connecting
        case .disconnecting: state = .disconnecting
        case .disconnected, .invalid:
            state = .off
            connectedAt = nil
        @unknown default:
            state = .off
            connectedAt = nil
        }
    }
}
