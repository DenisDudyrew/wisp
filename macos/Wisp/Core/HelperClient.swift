import Foundation

/// XPC-клиент privileged helper'а (com.denisdudyrew.wisp.helper).
/// Helper — launchd daemon от root: запускает sing-box с TUN-конфигом.
final class HelperClient: @unchecked Sendable {
    struct Status {
        let running: Bool
        let startedAt: Date?
        let lastError: String?
        let apiToken: String?
    }

    struct StartResult {
        let startedAt: Date
        let apiToken: String
    }

    enum ClientError: LocalizedError {
        case helperUnavailable
        case helperFailed(String)

        var errorDescription: String? {
            switch self {
            case .helperUnavailable:
                "Системный компонент Wisp недоступен. Установи Wisp.pkg с правами администратора, затем запусти Wisp из /Applications."
            case .helperFailed(let message):
                message
            }
        }
    }

    /// Передаёт только пользовательские параметры; конфиг строит привилегированный helper.
    func start(rawURIs: [String], selectedRawURI: String, mode: String,
               directDomains: [String], proxyDomains: [String],
               routingMode: String, allowLAN: Bool) async throws -> StartResult {
        let region = routingMode == "russia" ? await RussianLists.load() : ""
        return try await withConnection { proxy, reply in
            proxy.startTunnel(rawURIs, selectedRawURI: selectedRawURI, mode: mode,
                              directDomains: directDomains, proxyDomains: proxyDomains,
                              routingMode: routingMode, allowLAN: allowLAN, region: region) { error, startedAt, token in
                if let error {
                    reply(.failure(ClientError.helperFailed(error)))
                } else if let startedAt, let token {
                    reply(.success(StartResult(startedAt: startedAt, apiToken: token)))
                } else {
                    reply(.failure(ClientError.helperFailed("Helper не вернул состояние туннеля")))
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
                    lastError: dict["lastError"] as? String,
                    apiToken: dict["apiToken"] as? String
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

            let resultLock = NSLock()
            var finished = false
            let finish: (Result<T, Error>) -> Void = { result in
                resultLock.lock()
                guard !finished else {
                    resultLock.unlock()
                    return
                }
                finished = true
                resultLock.unlock()
                connection.invalidate()
                continuation.resume(with: result)
            }
            connection.invalidationHandler = {
                finish(.failure(ClientError.helperUnavailable))
            }
            connection.resume()

            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                finish(.failure(ClientError.helperFailed(error.localizedDescription)))
            } as? WispHelperProtocol

            guard let proxy else {
                finish(.failure(ClientError.helperUnavailable))
                return
            }
            body(proxy) { result in
                finish(result)
            }
            // A broken daemon must not leave the interface permanently in
            // the connecting state. The continuation is resolved once only.
            DispatchQueue.global().asyncAfter(deadline: .now() + 12) {
                finish(.failure(ClientError.helperUnavailable))
            }
        }
    }
}
