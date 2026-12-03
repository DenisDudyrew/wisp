import Foundation

/// Живые метрики из Clash API sing-box, запущенного privileged helper'ом
/// (127.0.0.1:19090, с одноразовым токеном). WebSocket /traffic даёт байты/сек,
/// /proxies — задержку активного outbound.
@MainActor
final class ClashMonitor: ObservableObject {
    @Published private(set) var downMbps: Double?
    @Published private(set) var upMbps: Double?
    @Published private(set) var activeDelayMs: Int?
    /// Тег фактически активного outbound (поле `now` группы wisp-auto).
    /// Может отличаться от выбранного в UI: группу переключает сам sing-box.
    @Published private(set) var activeTag: String?

    private let base = "127.0.0.1:19090"
    private var webSocketTask: URLSessionWebSocketTask?
    private var pollTask: Task<Void, Never>?
    private var running = false
    private var secret: String?

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config)
    }()

    func start(secret: String?) {
        guard !running else { return }
        self.secret = secret
        running = true
        openWebSocket(attempt: 0)
        startDelayPolling()
    }

    func stop() {
        running = false
        webSocketTask?.cancel()
        webSocketTask = nil
        pollTask?.cancel()
        pollTask = nil
        downMbps = nil
        upMbps = nil
        activeDelayMs = nil
        activeTag = nil
        secret = nil
    }

    // MARK: - Принудительная перепроверка группы

    /// Просит sing-box немедленно повторить urltest всей группы wisp-auto
    /// (GET /group/wisp-auto/delay вызывает форсированный urlTest с пересчётом
    /// выбора активной точки). Используется watchdog'ом, когда активная точка
    /// молча перестала проксировать трафик: не ждём фонового интервала группы.
    /// Возвращает true, если группа ответила успешно (это не гарантирует,
    /// что нашлась рабочая точка — результат проверяется повторной пробой).
    func forceGroupRecheck() async -> Bool {
        guard running,
              let url = URL(string: "http://\(base)/group/wisp-auto/delay?timeout=15000") else { return false }
        var request = URLRequest(url: url)
        // Таймаут запроса чуть больше таймаута самой пробы группы.
        request.timeoutInterval = 20
        if let secret { request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
        do {
            let (_, response) = try await session.data(for: request)
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            await pollDelay()
            return ok
        } catch {
            return false
        }
    }

    // MARK: - WebSocket /traffic

    private func openWebSocket(attempt: Int) {
        guard running, let url = URL(string: "ws://\(base)/traffic") else { return }
        var request = URLRequest(url: url)
        if let secret { request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
        let task = session.webSocketTask(with: request)
        webSocketTask = task
        task.resume()
        receive(task, attempt: attempt)
        // Проверяем, что соединение живое: если за 2с ни одного сообщения
        // и сокет уже закрыт — переподключаемся ниже в receive.
    }

    private func receive(_ task: URLSessionWebSocketTask, attempt: Int) {
        task.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.running, self.webSocketTask === task else { return }
                switch result {
                case .success(let message):
                    if case .string(let text) = message {
                        self.handleTraffic(text)
                    }
                    self.receive(task, attempt: attempt)
                case .failure:
                    self.scheduleReconnect(attempt: attempt)
                }
            }
        }
    }

    private func scheduleReconnect(attempt: Int) {
        guard running, attempt < 10 else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.running else { return }
            self.openWebSocket(attempt: attempt + 1)
        }
    }

    private func handleTraffic(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let up = json["up"] as? Double {
            upMbps = (up * 8 / 1_000_000 * 10).rounded() / 10
        }
        if let down = json["down"] as? Double {
            downMbps = (down * 8 / 1_000_000 * 10).rounded() / 10
        }
    }

    // MARK: - /proxies polling

    private func startDelayPolling() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollDelay()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func pollDelay() async {
        guard running, let url = URL(string: "http://\(base)/proxies") else { return }
        do {
            var request = URLRequest(url: url)
            if let secret { request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
            let (data, _) = try await session.data(for: request)
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let proxies = root["proxies"] as? [String: [String: Any]] else { return }
            let tag = (proxies["wisp-auto"]?["now"] as? String)
                ?? SharedConfig.sharedDefaults.string(forKey: SharedConfig.DefaultsKey.selectedConfigId)
            activeTag = tag
            guard let tag, let proxy = proxies[tag],
                  let history = proxy["history"] as? [[String: Any]],
                  let delay = history.last?["delay"] as? Int else { return }
            activeDelayMs = delay
        } catch {
            // API ещё не поднялся после старта туннеля — ждём следующего цикла.
        }
    }
}
