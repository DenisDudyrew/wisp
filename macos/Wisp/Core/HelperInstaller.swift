import ServiceManagement
import Foundation

/// Проверяет наличие helper, установленного системным PKG в /Applications.
/// Приложение не регистрирует root daemon самостоятельно: это делает installer,
/// который получает явное администраторское подтверждение.
@MainActor
final class HelperInstaller {
    static let shared = HelperInstaller()

    enum InstallError: LocalizedError {
        case packageRequired, approvalRequired

        var errorDescription: String? {
            if self == .approvalRequired {
                return "Разреши фоновую активность Wisp в разделе «Объекты входа и расширения» и повтори подключение."
            }
            return "Системный компонент Wisp не установлен. Установи Wisp.pkg из официального релиза в /Applications и запусти приложение оттуда."
        }
    }

    func ensureRegistered() async throws {
        let appURL = URL(fileURLWithPath: "/Applications/Wisp.app", isDirectory: true)
        let helperURL = appURL.appendingPathComponent("Contents/Library/LaunchServices/com.denisdudyrew.wisp.helper")
        let daemonURL = URL(fileURLWithPath: "/Library/LaunchDaemons/com.denisdudyrew.wisp.helper.v6.plist")
        guard Bundle.main.bundleURL.standardizedFileURL == appURL.standardizedFileURL,
              FileManager.default.isExecutableFile(atPath: helperURL.path),
              FileManager.default.fileExists(atPath: daemonURL.path) else {
            throw InstallError.packageRequired
        }
        if SMAppService.statusForLegacyPlist(at: daemonURL) == .requiresApproval,
           (try? await HelperClient().status()) == nil {
            SMAppService.openSystemSettingsLoginItems()
            throw InstallError.approvalRequired
        }
    }
}
