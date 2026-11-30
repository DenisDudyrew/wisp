import Foundation
import Libbox
import NetworkExtension

/// Мост между sing-box (libbox) и NetworkExtension.
/// OpenTun: настраивает NEPacketTunnelNetworkSettings по TunOptions
/// и возвращает fd packetFlow — sing-box читает/пишет пакеты через него.
final class ExtensionPlatformInterface: NSObject, LibboxPlatformInterfaceProtocol {
    private weak var provider: NEPacketTunnelProvider?

    init(provider: NEPacketTunnelProvider) {
        self.provider = provider
    }

    // MARK: - Tun

    func openTun(_ options: LibboxTunOptions?) throws -> Int32 {
        guard let provider, let options else {
            throw NSError(domain: "WispTunnel", code: 10, userInfo: [
                NSLocalizedDescriptionKey: "tun: no provider/options",
            ])
        }

        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "172.19.0.2")
        settings.mtu = NSNumber(value: options.getMTU())

        if options.getInet4Address().hasNext() {
            var addresses: [String] = []
            var masks: [String] = []
            let it = options.getInet4Address()
            while it.hasNext() {
                guard let prefix = it.next() else { break }
                addresses.append(prefix.address())
                masks.append(prefix.mask())
            }
            let v4 = NEIPv4Settings(addresses: addresses, subnetMasks: masks)
            var routes: [NEIPv4Route] = []
            let routeIt = options.getInet4RouteAddress()
            while routeIt.hasNext() {
                guard let prefix = routeIt.next() else { break }
                routes.append(NEIPv4Route(
                    destinationAddress: prefix.address(),
                    subnetMask: prefix.mask()
                ))
            }
            v4.includedRoutes = routes.isEmpty ? [.default()] : routes
            settings.ipv4Settings = v4
        }

        if options.getInet6Address().hasNext() {
            var addresses: [String] = []
            var prefixes: [NSNumber] = []
            let it = options.getInet6Address()
            while it.hasNext() {
                guard let prefix = it.next() else { break }
                addresses.append(prefix.address())
                prefixes.append(NSNumber(value: prefix.prefix()))
            }
            let v6 = NEIPv6Settings(addresses: addresses, networkPrefixLengths: prefixes)
            v6.includedRoutes = [.default()]
            settings.ipv6Settings = v6
        }

        let dns = NEDNSSettings(servers: ["223.5.5.5", "8.8.8.8"])
        dns.matchDomains = [""]
        settings.dnsSettings = dns

        let applied = DispatchSemaphore(value: 0)
        var settingsError: Error?
        provider.setTunnelNetworkSettings(settings) { error in
            settingsError = error
            applied.signal()
        }
        guard applied.wait(timeout: .now() + 20) == .success else {
            throw NSError(domain: "WispTunnel", code: 21, userInfo: [
                NSLocalizedDescriptionKey: "timed out applying tunnel network settings",
            ])
        }
        if let settingsError { throw settingsError }

        guard let fd = provider.packetFlow.value(forKeyPath: "socket.fileDescriptor") as? Int32 else {
            throw NSError(domain: "WispTunnel", code: 11, userInfo: [
                NSLocalizedDescriptionKey: "tun: no packetFlow fd",
            ])
        }
        return fd
    }

    // MARK: - Network (минимум для macOS)

    func usePlatformAutoDetectInterfaceControl() -> Bool { true }

    func autoDetectInterfaceControl(_ fd: Int32) throws {
        // На macOS sing-box сам биндится к default interface.
    }

    func underNetworkExtension() -> Bool { true }

    func includeAllNetworks() -> Bool { false }

    func readWIFIState() -> LibboxWIFIState {
        LibboxWIFIState("", wifiBSSID: "")
    }

    func clearDNSCache() {}

    func localDNSTransport() throws -> LibboxLocalDNSTransport {
        throw NSError(domain: "WispTunnel", code: 12, userInfo: [
            NSLocalizedDescriptionKey: "no platform DNS transport",
        ])
    }

    func findConnectionOwner(_ ipProtocol: Int32, sourceAddress: String?, sourcePort: Int32,
                             destinationAddress: String?, destinationPort: Int32) throws -> LibboxConnectionOwner {
        throw NSError(domain: "WispTunnel", code: 13, userInfo: [
            NSLocalizedDescriptionKey: "connection owner lookup unsupported on macOS",
        ])
    }

    func startDefaultInterfaceMonitor(_ listener: LibboxInterfaceUpdateListener?) throws {
        // TODO(этап 2): мониторинг смены сети для auto-failover
    }

    func closeDefaultInterfaceMonitor(_ listener: LibboxInterfaceUpdateListener?) throws {}

    func getInterfaces() throws -> LibboxNetworkInterfaceIterator {
        throw NSError(domain: "WispTunnel", code: 14, userInfo: [
            NSLocalizedDescriptionKey: "interface list unsupported",
        ])
    }

    func registerMyInterface(_ name: String?) {}

    // MARK: - Notifications

    func sendNotification(_ notification: LibboxNotification?) throws {}

    func cancelNotification(_ identifier: String?, typeID: Int32) throws {}

    // MARK: - Neighbor / shell / bridge — не используем

    func startNeighborMonitor(_ listener: LibboxNeighborUpdateListener?) throws {}

    func closeNeighborMonitor(_ listener: LibboxNeighborUpdateListener?) throws {}

    func usePlatformShell() -> Bool { false }

    func checkPlatformShell() throws {
        throw NSError(domain: "WispTunnel", code: 15)
    }

    func openShellSession(_ user: LibboxPlatformUser?, command: String?,
                          environ: LibboxStringIterator?, term: String?,
                          rows: Int32, cols: Int32) throws -> LibboxShellSession {
        throw NSError(domain: "WispTunnel", code: 16)
    }

    func lookupUser(_ username: String?) throws -> LibboxPlatformUser {
        throw NSError(domain: "WispTunnel", code: 17)
    }

    func lookupSFTPServer() throws -> String {
        throw NSError(domain: "WispTunnel", code: 18)
    }

    func readSystemSSHHostKey() throws -> String {
        throw NSError(domain: "WispTunnel", code: 19)
    }

    func tailscaleHostname() -> String { "" }

    func usePlatformBridge() -> Bool { false }

    func createBridge(_ options: LibboxBridgeOptions?) throws -> LibboxBridgeSession {
        throw NSError(domain: "WispTunnel", code: 20)
    }
}
