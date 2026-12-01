import Foundation
import Libbox
import NetworkExtension

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private var commandServer: LibboxCommandServer?
    private var platformInterface: ExtensionPlatformInterface?

    override func startTunnel(options: [String: NSObject]?) async throws {
        let configId = (options?["configId"] as? String)
            ?? SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.selectedConfigId)
        guard let configId, let rawUri = ConfigStore.shared.rawUri(for: configId) else {
            throw NSError(domain: "WispTunnel", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "no config selected",
            ])
        }

        // sing-box тестирует все профили при автоматических режимах и ведёт
        // соединения через лучший узел. Ручной режим оставляет выбранный профиль.
        let mode = SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.smartMode) ?? "auto"
        let directDomains = (SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.directDomains) ?? "")
            .split(whereSeparator: \.isNewline).map(String.init)
        let proxyDomains = (SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.proxyDomains) ?? "")
            .split(whereSeparator: \.isNewline).map(String.init)
        let configContent = try singboxSmartConfig(
            rawUris: ConfigStore.shared.allRawUris(),
            selectedRawUri: rawUri,
            mode: mode,
            directDomains: directDomains,
            proxyDomains: proxyDomains,
            tunName: "utun"
        )

        let paths = FilePath.shared(appGroup: SharedConfig.appGroup)
        let setupOptions = LibboxSetupOptions()
        setupOptions.basePath = paths.base.path
        setupOptions.workingPath = paths.working.path
        setupOptions.tempPath = paths.temp.path
        setupOptions.commandServerListenPort = 6264
        var setupError: NSError?
        LibboxSetup(setupOptions, &setupError)
        if let setupError { throw setupError }

        let platform = ExtensionPlatformInterface(provider: self)
        platformInterface = platform

        var serverError: NSError?
        guard let server = LibboxNewCommandServer(self, platform, &serverError) else {
            throw serverError ?? NSError(domain: "WispTunnel", code: 2)
        }
        try server.start()
        try server.startOrReloadService(configContent, options: nil)
        commandServer = server
    }

    override func stopTunnel(with reason: NEProviderStopReason) async {
        if let server = commandServer {
            try? server.closeService()
            server.close()
            commandServer = nil
        }
        platformInterface = nil
    }

    override func handleAppMessage(_ messageData: Data) async -> Data? {
        nil
    }
}

extension PacketTunnelProvider: LibboxCommandServerHandlerProtocol {
    func serviceStop() throws {}

    func serviceReload() throws {}

    func getSystemProxyStatus() throws -> LibboxSystemProxyStatus {
        LibboxSystemProxyStatus()
    }

    func setSystemProxyEnabled(_ enabled: Bool) throws {}

    func triggerNativeCrash() throws {}

    func writeDebugMessage(_ message: String?) {
        NSLog("[libbox] %@", message ?? "")
    }

    func connectSSHAgent(_ ret0_: UnsafeMutablePointer<Int32>?) throws {
        ret0_?.pointee = -1
    }
}

/// Каталоги внутри App Group для рабочих файлов sing-box.
struct FilePath {
    let base: URL
    let working: URL
    let temp: URL

    static func shared(appGroup: String) -> FilePath {
        let base = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)!
            .appendingPathComponent("libbox", isDirectory: true)
        let working = base.appendingPathComponent("working", isDirectory: true)
        let temp = base.appendingPathComponent("temp", isDirectory: true)
        try? FileManager.default.createDirectory(at: working, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        return FilePath(base: base, working: working, temp: temp)
    }
}
