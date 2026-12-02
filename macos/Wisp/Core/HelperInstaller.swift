import Foundation

/// Проверяет наличие helper, установленного системным PKG в /Applications.
/// Приложение не регистрирует root daemon самостоятельно: это делает installer,
/// который получает явное администраторское подтверждение.
@MainActor
final class HelperInstaller {
    static let shared = HelperInstaller()

    enum InstallError: LocalizedError {
        case packageRequired

        var errorDescription: String? {
            "Системный компонент Wisp не установлен. Установи Wisp.pkg из официального релиза в /Applications и запусти приложение оттуда."
        }
    }

    func ensureRegistered() throws {
        let appURL = URL(fileURLWithPath: "/Applications/Wisp.app", isDirectory: true)
        let helperURL = appURL.appendingPathComponent("Contents/Library/LaunchServices/com.denisdudyrew.wisp.helper")
        let daemonURL = URL(fileURLWithPath: "/Library/LaunchDaemons/com.denisdudyrew.wisp.helper.v5.plist")
        guard Bundle.main.bundleURL.standardizedFileURL == appURL.standardizedFileURL,
              FileManager.default.isExecutableFile(atPath: helperURL.path),
              FileManager.default.fileExists(atPath: daemonURL.path) else {
            throw InstallError.packageRequired
        }
    }
}
