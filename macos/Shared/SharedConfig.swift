import Foundation

/// Общие константы app <-> NetworkExtension.
enum SharedConfig {
    static let appGroup = "group.com.denisdudyrew.wisp"
    static let tunnelBundleId = "com.denisdudyrew.wisp.app.tunnel"

    /// Keychain access group для конфигов (секреты: пароли, uuid в raw URI).
    static let keychainGroup = "com.denisdudyrew.wisp.shared"

    enum DefaultsKey {
        static let selectedConfigId = "selectedConfigId"
        static let smartMode = "smartMode"
        static let directDomains = "directDomains"
        static let proxyDomains = "proxyDomains"
        static let connectOnDemand = "connectOnDemand"
    }

    static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroup)!
    }

    static var sharedContainerURL: URL {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup
        )!
    }
}
