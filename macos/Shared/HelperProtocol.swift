import Foundation

/// Mach-сервис privileged helper'а (launchd daemon, root).
/// Должен совпадать с Label в Helper/com.denisdudyrew.wisp.helper.plist.
let kWispHelperMachService = "com.denisdudyrew.wisp.helper"

/// Bundle id основного приложения: helper принимает XPC-соединения только от него.
let kWispAppBundleId = "com.denisdudyrew.wisp.app"

/// XPC-протокол между приложением Wisp и privileged helper'ом.
/// Все типы — property-list совместимые (String/Date/Bool/NSDictionary).
@objc(WispHelperProtocol)
protocol WispHelperProtocol {
    /// Записывает sing-box конфиг и запускает туннель.
    /// reply: error == nil — успех, startedAt — момент запуска ядра.
    func startTunnel(_ configJSON: String, withReply reply: @escaping (String?, Date?) -> Void)

    /// Останавливает туннель (SIGTERM sing-box — маршруты и utun убираются ядром).
    func stopTunnel(withReply reply: @escaping (String?) -> Void)

    /// Текущее состояние: ["running": Bool, "startedAt": Date?, "lastError": String?].
    func status(withReply reply: @escaping (NSDictionary) -> Void)
}
