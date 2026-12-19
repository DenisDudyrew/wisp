import Foundation

// Test VPNManager with an in-memory profile and a helper that starts no processes.
@MainActor
final class HelperClient {
    static var starts: [(String, String, String, Bool)] = []
    static var stopCount = 0
    static var rejectNextStart = false

    private enum StartError: Error { case rejected }
    struct Status {
        var running: Bool
        var startedAt: Date?
        var apiToken: String?
        var lastError: String?
    }

    struct StartResult {
        let startedAt = Date()
        let apiToken = UUID().uuidString
    }

    func start(rawURIs: [String], selectedRawURI: String, mode: String,
               directDomains: [String], proxyDomains: [String],
               routingMode: String, allowLAN: Bool) async throws -> StartResult {
        Self.starts.append((selectedRawURI, mode, routingMode, allowLAN))
        if Self.rejectNextStart {
            Self.rejectNextStart = false
            throw StartError.rejected
        }
        return StartResult()
    }

    func stop() async throws { Self.stopCount += 1 }
    func status() async throws -> Status? { nil }
}

@MainActor
struct SharedConfig {
    enum DefaultsKey {
        static let selectedConfigId = "selected"
        static let smartMode = "mode"
        static let routingMode = "routingMode"
        static let allowLAN = "allowLAN"
        static let directDomains = "direct"
        static let proxyDomains = "proxy"
    }

    struct Defaults {
        func bool(forKey key: String) -> Bool { Defaults.values[key] == "true" }
        func string(forKey key: String) -> String? {
            Defaults.values[key]
        }

        static var values = [DefaultsKey.selectedConfigId: "test"]
    }

    static let sharedDefaults = Defaults()
}

@MainActor
struct ConfigStore {
    static let shared = Self()
    private let uris = ["test": "socks5://example.com:1080", "other": "socks5://example.org:1080"]
    func rawUri(for id: String) -> String? { uris[id] }
    struct StoredConfig { let id: String, name: String, rawUri: String }
    func loadAll() -> [StoredConfig] {
        uris.map { StoredConfig(id: $0.key, name: $0.key == "other" ? "NL LTE 2" : "Standard", rawUri: $0.value) }
    }
}

@MainActor
struct HelperInstaller {
    static let shared = Self()
    func ensureRegistered() async throws {}
}

@main
@MainActor
enum VPNManagerStateTests {
    static func main() async {
        for name in ["LTE", "NL-lte_2", "🇳🇱 #1 LtE 1", "LTE2"] { precondition(VPNManager.mobileOnly(name)) }
        for name in ["FILTER", "Wi-Fi", "ALTEA"] { precondition(!VPNManager.mobileOnly(name)) }
        for name in ["🇷🇺 SMART-2 Россия", "🇷🇺 Moscow", "SMART-Россия [S+]", "RU-1", "Russia", "рф", "LTE"] {
            precondition(VPNManager.excludedFromAutomatic(name), name)
        }
        for name in ["🇳🇱 RU", "Cyprus", "SMART-Швеция"] { precondition(!VPNManager.excludedFromAutomatic(name)) }
        let vpn = VPNManager.shared
        await vpn.connect()
        precondition(HelperClient.starts.last?.2 == "custom" && HelperClient.starts.last?.3 == false)
        guard let first = vpn.clashAPIToken else { fatalError("Missing session token") }
        precondition(vpn.state == .verifying, "A running helper does not establish traffic health")
        vpn.reportHealth(false, for: first)
        if case .degraded = vpn.state {} else { fatalError("Failed verification must be visible") }
        precondition(vpn.state.canDisconnect, "The user must be able to stop a degraded tunnel")

        vpn.reportHealth(true, for: first)
        precondition(vpn.state == .on, "A successful probe must recover the connected state")
        await vpn.toggle()
        let deadline = ContinuousClock.now + .seconds(2)
        while vpn.state != .off && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        precondition(vpn.state == .off, "Disconnect must clear the session")

        await vpn.connect()
        guard let second = vpn.clashAPIToken else { fatalError("Missing new session token") }
        precondition(first != second)
        vpn.reportHealth(true, for: first)
        precondition(vpn.state == .verifying, "A delayed probe must not validate the new session")
        vpn.reportHealth(true, for: second)
        precondition(vpn.state == .on)

        SharedConfig.Defaults.values[SharedConfig.DefaultsKey.smartMode] = "manual"
        SharedConfig.Defaults.values[SharedConfig.DefaultsKey.routingMode] = "russia"
        SharedConfig.Defaults.values[SharedConfig.DefaultsKey.allowLAN] = "true"
        let switchedMode = await vpn.reconnect(rankedConfigId: "other")
        precondition(switchedMode && vpn.sessionMode == "manual")
        precondition(HelperClient.starts.last?.0 == ConfigStore.shared.rawUri(for: "test"))
        precondition(HelperClient.stopCount == 2 && vpn.state == .verifying)

        SharedConfig.Defaults.values[SharedConfig.DefaultsKey.selectedConfigId] = "other"
        let switchedPoint = await vpn.reconnect(rankedConfigId: nil)
        precondition(switchedPoint && vpn.clashAPIToken != second)
        precondition(HelperClient.starts.last?.0 == ConfigStore.shared.rawUri(for: "other"))

        SharedConfig.Defaults.values[SharedConfig.DefaultsKey.smartMode] = "auto"
        HelperClient.rejectNextStart = true
        SharedConfig.Defaults.values[SharedConfig.DefaultsKey.routingMode] = "all"
        SharedConfig.Defaults.values[SharedConfig.DefaultsKey.allowLAN] = "false"
        let rejected = await vpn.reconnect(rankedConfigId: "test")
        precondition(!rejected && vpn.sessionMode == "manual" && vpn.state == .verifying)
        precondition(HelperClient.starts.suffix(2).map { $0.2 } == ["all", "russia"])
        precondition(HelperClient.starts.suffix(2).map { $0.3 } == [false, true])
        precondition(HelperClient.starts.suffix(2).map { $0.1 } == ["auto", "manual"])
        precondition(HelperClient.starts.last?.0 == ConfigStore.shared.rawUri(for: "other"))

        let switchedBack = await vpn.reconnect(rankedConfigId: "other")
        precondition(switchedBack && vpn.sessionMode == "auto")
        precondition(HelperClient.starts.last?.0 == ConfigStore.shared.rawUri(for: "test"))
        HelperClient.rejectNextStart = true
        let starts = HelperClient.starts.count
        let refresh = await vpn.reconnect(rankedConfigId: "other", profilesChanged: true)
        precondition(!refresh && HelperClient.starts.count == starts + 1)
        precondition(!vpn.state.canDisconnect && vpn.clashAPIToken == nil)
        await vpn.connect()
        precondition(vpn.state.canDisconnect)
        let stops = HelperClient.stopCount
        await vpn.shutdown()
        await vpn.connect()
        await vpn.shutdown()
        precondition(HelperClient.stopCount == stops + 1 && vpn.state == .off && vpn.clashAPIToken == nil)
        print("VPNManager state checks passed")
    }
}
