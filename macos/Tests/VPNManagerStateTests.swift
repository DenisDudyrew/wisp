import Foundation

// Test VPNManager with an in-memory profile and a helper that starts no processes.
@MainActor
final class HelperClient {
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
               directDomains: [String], proxyDomains: [String]) async throws -> StartResult {
        StartResult()
    }

    func stop() async throws {}
    func status() async throws -> Status? { nil }
}

@MainActor
struct SharedConfig {
    enum DefaultsKey {
        static let selectedConfigId = "selected"
        static let smartMode = "mode"
        static let directDomains = "direct"
        static let proxyDomains = "proxy"
    }

    struct Defaults {
        func string(forKey key: String) -> String? {
            key == DefaultsKey.selectedConfigId ? "test" : nil
        }
    }

    static let sharedDefaults = Defaults()
}

@MainActor
struct ConfigStore {
    static let shared = Self()
    private let uri = "socks5://example.com:1080"
    func rawUri(for id: String) -> String? { id == "test" ? uri : nil }
    func allRawUris() -> [String] { [uri] }
}

@MainActor
struct HelperInstaller {
    static let shared = Self()
    func ensureRegistered() throws {}
}

@MainActor
struct QualityHistoryStore {
    static let shared = Self()
    func record(_ samples: [(id: String, latencyMs: Int?)]) {}
}

@main
@MainActor
enum VPNManagerStateTests {
    static func main() async {
        let vpn = VPNManager.shared
        await vpn.connect()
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
        print("VPNManager state checks passed")
    }
}
