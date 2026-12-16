import Foundation

/// Mach-сервис privileged helper'а (launchd daemon, root).
/// Должен совпадать с Label в plist нового Wisp helper'а.
// Bump when the helper protocol or registered executable path changes so a
// previously installed launchd job cannot keep serving an older implementation.
let kWispHelperMachService = "com.denisdudyrew.wisp.helper.v6"
let kWispHelperBundleId = "com.denisdudyrew.wisp.helper.v6"

/// Bundle id основного приложения: helper принимает XPC-соединения только от него.
let kWispAppBundleId = "com.denisdudyrew.wisp.app"

/// XPC-протокол между приложением Wisp и privileged helper'ом.
/// Все типы — property-list совместимые (String/Date/Bool/NSDictionary).
@objc(WispHelperProtocol)
protocol WispHelperProtocol {
    /// Принимает только пользовательские параметры, сам собирает и проверяет
    /// sing-box конфиг, затем запускает туннель. Конфиг от приложения не доверяем.
    func startTunnel(_ rawURIs: [String], selectedRawURI: String, mode: String,
                     directDomains: [String], proxyDomains: [String],
                     routingMode: String, allowLAN: Bool, region: String,
                     withReply reply: @escaping (String?, Date?, String?) -> Void)

    /// Останавливает туннель (SIGTERM sing-box — маршруты и utun убираются ядром).
    func stopTunnel(withReply reply: @escaping (String?) -> Void)

    /// Состояние и токен локального API доступны только XPC-клиенту Wisp.
    func status(withReply reply: @escaping (NSDictionary) -> Void)
}
