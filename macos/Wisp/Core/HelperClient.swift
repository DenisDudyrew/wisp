import Foundation

/// XPC-клиент privileged helper'а (com.denisdudyrew.wisp.helper).
/// Helper — launchd daemon от root: запускает sing-box с TUN-конфигом.
final class HelperClient: @unchecked Sendable {
    struct Status {
        let running: Bool
        let startedAt: Date?
        let lastError: String?
    }

    enum ClientError: LocalizedError {
        case helperUnavailable
        case helperFailed(String)

        var errorDescription: String? {
            switch self {
            case .helperUnavailable:
                "Фоновый компонент Wisp недоступен. Разреши его в Системных настройках → Основные → Объекты входа и расширения, затем попробуй снова."
            case .helperFailed(let message):
                message
            }
        }
    }

    /// Записывает конфиг в helper и запускает туннель. Возвращает момент запуска.
    func start(configJSON: String) async throws -> Date {
        try await withConnection { proxy, reply in
            proxy.startTunnel(configJSON) { error, startedAt in
                if let error {
                    reply(.failure(ClientError.helperFailed(error)))
                } else {
                    reply(.success(startedAt ?? Date()))
                }
            }
        }
    }

    func stop() async throws {
        let _: Void = try await withConnection { proxy, reply in
            proxy.stopTunnel { error in
                if let error {
                    reply(.failure(ClientError.helperFailed(error)))
                } else {
                    reply(.success(()))
                }
            }
        }
    }

    /// nil — helper недоступен (не зарегистрирован/не одобрен); это не ошибка состояния.
    func status() async throws -> Status? {
        try await withConnection { proxy, reply in
            proxy.status { dict in
                let status = Status(
                    running: dict["running"] as? Bool ?? false,
                    startedAt: dict["startedAt"] as? Date,
                    lastError: dict["lastError"] as? String
                )
                reply(.success(status))
            }
        }
    }

    // MARK: - connection plumbing

    private func withConnection<T>(
        _ body: @escaping (WispHelperProtocol, @escaping (Result<T, Error>) -> Void) -> Void
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let connection = NSXPCConnection(machServiceName: kWispHelperMachService, options: .privileged)
            connection.remoteObjectInterface = NSXPCInterface(with: WispHelperProtocol.self)

            var resumed = false
            let finish: (Result<T, Error>) -> Void = { result in
                connection.invalidate()
                continuation.resume(with: result)
            }
            connection.invalidationHandler = {
                guard !resumed else { return }
                resumed = true
                finish(.failure(ClientError.helperUnavailable))
            }
            connection.resume()

            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                guard !resumed else { return }
                resumed = true
                finish(.failure(ClientError.helperFailed(error.localizedDescription)))
            } as? WispHelperProtocol

            guard let proxy else {
                resumed = true
                finish(.failure(ClientError.helperUnavailable))
                return
            }
            body(proxy) { result in
                resumed = true
                finish(result)
            }
        }
    }
}
