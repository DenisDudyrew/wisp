import Foundation
import ServiceManagement

/// Регистрация privileged helper'а как launchd daemon через SMAppService.
///
/// Daemon plist лежит в Wisp.app/Contents/Library/LaunchDaemons/, бинарник —
/// в Contents/Library/LaunchServices/. Первый запуск туннеля требует одного
/// подтверждения в Системных настройках → Основные → «Объекты входа и
/// расширения». Платный Apple Developer аккаунт не нужен: SMAppService
/// проверяет бандл по идентификатору, а не по сертификату.
@MainActor
final class HelperInstaller {
    static let shared = HelperInstaller()

    enum InstallError: LocalizedError {
        case requiresApproval
        case notFound
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .requiresApproval:
                "macOS просит разрешить фоновый компонент Wisp: Системные настройки → Основные → Объекты входа и расширения → Wisp. После включения нажми «Подключить» ещё раз."
            case .notFound:
                "Не найден фоновый компонент внутри Wisp.app — переустанови приложение."
            case .failed(let message):
                "Не удалось зарегистрировать фоновый компонент: \(message)"
            }
        }
    }

    private let service = SMAppService.daemon(plistName: SharedConfig.daemonPlistName)

    /// Гарантирует, что daemon зарегистрирован и одобрен, иначе бросает InstallError.
    func ensureRegistered() throws {
        switch service.status {
        case .enabled:
            return
        case .notRegistered:
            do {
                try service.register()
            } catch {
                throw InstallError.failed(error.localizedDescription)
            }
            if service.status != .enabled {
                SMAppService.openSystemSettingsLoginItems()
                throw InstallError.requiresApproval
            }
        case .requiresApproval:
            SMAppService.openSystemSettingsLoginItems()
            throw InstallError.requiresApproval
        case .notFound:
            throw InstallError.notFound
        @unknown default:
            throw InstallError.failed("неизвестный статус SMAppService")
        }
    }
}
