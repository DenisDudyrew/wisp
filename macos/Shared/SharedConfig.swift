import Foundation

/// Общие константы приложения.
///
/// Раньше здесь жили App Group и Keychain access group для связки
/// app ↔ NetworkExtension. После перехода на privileged helper
/// (launchd daemon + sing-box CLI) расширения больше нет: приложение
/// одно, общие контейнеры не нужны — defaults стандартные, конфиг
/// helper'у передаётся целиком по XPC.
enum SharedConfig {
    /// Имя launchd-plist'а helper'а в Contents/Library/LaunchDaemons.
    // v2 deliberately avoids the legacy SMTest registration that used the
    // same launchd label while resolving its helper from a different bundle.
    static let daemonPlistName = "com.denisdudyrew.wisp.helper.plist"

    enum DefaultsKey {
        static let selectedConfigId = "selectedConfigId"
        static let smartMode = "smartMode"
        static let directDomains = "directDomains"
        static let proxyDomains = "proxyDomains"
        static let connectOnDemand = "connectOnDemand"
    }

    static var sharedDefaults: UserDefaults {
        .standard
    }
}
