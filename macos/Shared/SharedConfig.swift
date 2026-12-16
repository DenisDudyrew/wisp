import Foundation

/// Общие константы приложения.
///
/// Общие ключи пользовательских настроек. Системный helper устанавливается
/// пакетом отдельно и принимает ограниченные параметры через XPC.
enum SharedConfig {
    enum DefaultsKey {
        static let selectedConfigId = "selectedConfigId"
        static let smartMode = "smartMode"
        static let routingMode = "routingMode"
        static let allowLAN = "allowLAN"
        static let directDomains = "directDomains"
        static let proxyDomains = "proxyDomains"
        static let connectOnDemand = "connectOnDemand"
        static let failoverNotifications = "failoverNotifications"
        static let pointSortOrder = "pointSortOrder"
    }

    static var sharedDefaults: UserDefaults {
        .standard
    }
}
