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
        case .requiresApproval:
            SMAppService.openSystemSettingsLoginItems()
            throw InstallError.requiresApproval
        case .notRegistered, .notFound:
            // macOS 26: для daemon'а, которого BTM ещё не видел, статус может
            // быть .notFound, а не .notRegistered — регистрируем в любом случае.
            // .notFound здесь НЕ значит «plist потерян»: если бы его не было
            // в бандле, register() ниже бросил бы соответствующую ошибку.
            do {
                try service.register()
            } catch {
                // Повторная регистрация существующей записи отвечает
                // "Operation not permitted" — это не сбой, смотрим итоговый статус.
                if service.status == .notFound {
                    throw InstallError.failed(error.localizedDescription)
                }
            }
            switch service.status {
            case .enabled:
                return
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
                throw InstallError.requiresApproval
            case .notFound:
                throw InstallError.notFound
            default:
                throw InstallError.failed("статус \(service.status.rawValue) после регистрации")
            }
        @unknown default:
            throw InstallError.failed("неизвестный статус SMAppService")
        }
    }
}
